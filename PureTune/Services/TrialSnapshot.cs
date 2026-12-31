using CloudLitePlayer.Models;

namespace CloudLitePlayer.Services;

// 仅记录单曲结果，禁止把一次成功扩展成整个账号的免费时长。
internal sealed record TrialSnapshot(PlaybackCacheKey Key, string Account, TrackItem Track, DateTimeOffset At,
    bool Playable = false)
{
    internal bool IsValid(string? account, bool current, DateTimeOffset now) =>
        current && account != null && Account == account && now >= At && now - At < TimeSpan.FromMinutes(5);

    internal static bool InScope(int mode, MusicSource source, MusicSource active) =>
        source is MusicSource.Netease or MusicSource.QQ &&
        (mode == 2 || mode == 1 && source == active);

    internal static bool MayNotify(int mode, MusicSource source, MusicSource active, bool paid, bool verified) =>
        verified && !paid && InScope(mode, source, active);

    // 仅按登录会话区分，播放音质及其缓存版本不参与权益判断。
    internal static PlaybackCacheKey KeyFor(TrackItem track, int qqRevision, long neteaseStamp) =>
        new(track.Source, track.Id, AudioQuality.Standard, track.Source == MusicSource.QQ ? qqRevision : 0,
            track.Source == MusicSource.Netease ? neteaseStamp : -1);

    internal static bool TryObserve(ref bool observed, int mode, TrackItem track, MusicSource active,
        TimeSpan position, TimeSpan duration, out bool preview)
    {
        preview = false;
        if (observed || position.TotalSeconds < 0.2 || !InScope(mode, track.Source, active)) return false;
        preview = IsPreview(track.DurationMs, duration.TotalSeconds);
        if (!preview && !IsFull(track.DurationMs, duration.TotalSeconds)) return false;
        observed = true;
        return true;
    }

    internal static bool IsPreview(long expectedMs, double actualSeconds) =>
        expectedMs > 60000 && actualSeconds is >= 25 and <= 35;

    internal static bool IsFull(long expectedMs, double actualSeconds) =>
        expectedMs > 60000 && actualSeconds > 35 && Math.Abs(actualSeconds - expectedMs / 1000d) <= 3;
}
