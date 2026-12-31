using CloudLitePlayer.Models;

namespace CloudLitePlayer.Services;

// Only native edits reach this class. Re-resolve the directory before each
// edit, as QQ dirId alone can be reused after a playlist is deleted.
internal sealed class PlaylistSongEditor(
    Func<bool> sameAccount,
    Func<Task<List<PlaylistItem>>> library,
    Func<PlaylistItem, Task<List<TrackItem>>> read,
    Func<PlaylistItem, TrackItem, bool, Task<bool>> write,
    Action<PlaylistItem, List<TrackItem>> refresh)
{
    internal static bool CanEdit(PlaylistItem p) => p.IsMine && p.IsLikedPlaylist != true && p.Source switch
    {
        MusicSource.Netease => p.Id > 0 && p.ExternalKind == 0 && p.IsLikedPlaylist == false,
        MusicSource.QQ => p.ExternalKind is > 0 and not 201 &&
            long.TryParse(p.ExternalId, out long tid) && tid > 0 && p.Id == -tid,
        _ => false
    };

    private static bool SamePlaylist(PlaylistItem x, PlaylistItem expected) =>
        CanEdit(x) && x.Source == expected.Source && x.Id == expected.Id &&
        x.ExternalKind == expected.ExternalKind && x.ExternalId == expected.ExternalId;

    internal static bool CanWrite(TrackItem t) => t.Source switch
    {
        MusicSource.QQ => t.Id is < 0 and > long.MinValue && !t.IsSyntheticQqId,
        MusicSource.Netease => t.Id > 0 && (t.CloudSongId == 0 || t.HasCloudCatalogMatch),
        _ => false
    };

    internal async Task<string> EditAsync(TrackItem song, PlaylistItem? from, PlaylistItem? to)
    {
        bool Valid(PlaylistItem? p) => p == null || (p.Source == song.Source && CanEdit(p));
        if (!CanWrite(song) || !Valid(from) || !Valid(to) || from?.Id == to?.Id)
            return "仅支持同平台的不同自建歌单";

        bool Matches(TrackItem t) => t.Source == song.Source && t.Id == song.Id && CanWrite(t);
        void CheckAccount()
        {
            if (!sameAccount()) throw new InvalidOperationException();
        }

        async Task<List<TrackItem>> Read(PlaylistItem p)
        {
            CheckAccount();
            var songs = await read(p);
            CheckAccount();
            return songs;
        }

        async Task<bool> Change(PlaylistItem list, TrackItem item, bool add)
        {
            CheckAccount();
            var latest = await library();
            CheckAccount();
            var owned = latest.SingleOrDefault(x => SamePlaylist(x, list));
            if (owned == null) return false;
            // 只提交一次。网络超时或响应不完整时，以同一账号的完整回读为准。
            try { await write(owned, item, add); }
            catch (Exception) when (sameAccount()) { /* 仍须核对一次实际结果 */ }
            CheckAccount();
            for (int i = 0; i < 3; i++)
            {
                if (i > 0) await Task.Delay(250 * i);
                var songs = await Read(list);
                if (songs.Any(Matches) != add) continue;
                refresh(list, songs);
                return true;
            }
            return false;
        }

        try
        {
            CheckAccount();
            var lists = await library();
            CheckAccount();
            bool Owns(PlaylistItem? p) => p == null || lists.Any(x => SamePlaylist(x, p));
            if (!Owns(from) || !Owns(to)) return "歌单归属已变化，请刷新后再试";

            if (from != null && !(await Read(from)).Any(Matches)) return "原歌单中未找到这首歌";
            if (to != null)
            {
                if ((await Read(to)).Any(Matches)) return "目标歌单已包含这首歌，保留原歌单";
                if (!await Change(to, song, true)) return "无法确认添加结果，请刷新查看，未移除原曲";
                if (from == null) return $"已添加到「{to.Name}」";
                    // 两个平台均没有在此处提供原子移动，其他客户端可随时移除目标里的歌曲。
                return $"已复制到「{to.Name}」，原歌单已保留";
            }
            if (!await Change(from!, song, false)) return "无法确认移除结果，请刷新查看";
            return $"已从「{from!.Name}」移除";
        }
        catch
        {
            return "无法核对歌单或账号，请刷新后再试";
        }
    }
}

// 账号变更和歌单写入共用此门。等待期间不阻塞 UI 线程，也不影响播放器的 RPC。
internal sealed class PlaylistSessionGate
{
    private readonly SemaphoreSlim gate = new(1, 1);

    internal async Task<IDisposable> EnterAsync(CancellationToken ct = default)
    {
        await gate.WaitAsync(ct).ConfigureAwait(false);
        return new Lease(gate);
    }

    private sealed class Lease(SemaphoreSlim semaphore) : IDisposable
    {
        public void Dispose() => semaphore.Release();
    }
}

// 编辑前发出的网络读取及已排队的写盘都携带版本。后台写入按键串行，避免旧写后完成。
internal sealed class PlaylistCacheRevision
{
    private readonly object disk = new();
    private long version;
    internal long Version => Interlocked.Read(ref version);
    internal long Advance() => Interlocked.Increment(ref version);

    internal void Write(long expected, Action save)
    {
        lock (disk)
        {
            if (Version == expected) save();
        }
    }

    internal static string Key(MusicSource source, string? owner, long id, string externalId, int kind)
    {
        string prefix = source == MusicSource.QQ ? "qq" : "ne";
        string identity = $"{owner ?? "anon"}:{id}:{externalId}";
        var hash = System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(identity));
        return $"{prefix}_{Convert.ToHexString(hash)}_{kind}";
    }
}

// 创建无幂等键。响应丢失后只刷新，不自动补发，也不允许本次会话重复提交未确认的同名请求。
internal sealed class PlaylistCreation
{
    private readonly HashSet<(MusicSource Source, string Owner, string Name)> pending = [];

    internal async Task<string> CreateAsync(MusicSource source, string owner, string name, Func<bool> current,
        Func<Task<List<PlaylistItem>>> library, Func<Task<long>> create, Action<List<PlaylistItem>> publish)
    {
        var key = (source, owner, name.Trim().ToUpperInvariant());
        bool Matches(PlaylistItem p) => p.IsMine && p.Source == source &&
            string.Equals(p.Name.Trim(), name.Trim(), StringComparison.OrdinalIgnoreCase);
        const string unknown = "未确认创建结果，请先刷新核对，暂不重复创建同名歌单";
        const string switched = "账号已变更，请重新加载";
        if (!current()) return switched;
        var before = await library();
        if (!current()) return switched;
        if (before.Any(Matches))
        {
            pending.Remove(key);
            publish(before);
            return "已有同名自建歌单，未重复创建";
        }
        if (!pending.Add(key)) return unknown;
        long id = 0;
        try { id = await create(); }
        catch (Exception) { /* 只回读，不重放创建请求 */ }
        if (!current()) return switched;
        List<PlaylistItem> after;
        try { after = await library(); }
        catch (Exception) { return unknown; }
        if (!current()) return switched;
        publish(after);
        if (!after.Any(p => Matches(p) && (id <= 0 ||
                (source == MusicSource.QQ ? p.ExternalKind : p.Id) == id))) return unknown;
        pending.Remove(key);
        return "已在自建歌单中确认「" + name + "」";
    }
}
