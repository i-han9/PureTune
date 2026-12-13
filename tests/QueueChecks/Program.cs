using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

// Offline regression checks. No login, files in the installed player, or playback needed.
internal static class QueueChecks
{
    private static void Require(bool result, string message)
    {
        if (!result) throw new InvalidOperationException(message);
    }

    private static async Task CheckCollectAsync(MusicSource source)
    {
        bool qq = source == MusicSource.QQ;
        var liked = new PlaylistItem { Id = 1, Name = "Liked", IsMine = true, Source = source,
            ExternalKind = qq ? 201 : 5, ExternalId = "11" };
        var target = new PlaylistItem { Id = 2, Name = "Mine", IsMine = true, Source = source,
            ExternalKind = qq ? 2 : 0, ExternalId = "22" };
        var other = new PlaylistItem { Id = 3, IsMine = true, Source = qq ? MusicSource.Netease : MusicSource.QQ,
            ExternalKind = qq ? 0 : 2, ExternalId = "33" };
        var followed = new PlaylistItem { Id = 4, Source = source, ExternalKind = target.ExternalKind, ExternalId = "44" };
        var song = new TrackItem { Id = 42, Name = "Collect", Source = source, ExternalId = "track42", IsLiked = true };
        PlaylistItem[] lists = [liked, target, other, followed];
        Require(PlaylistSongEditor.Destinations(lists, song, null).SequenceEqual([target]), "Only own editable playlists");
        Require(PlaylistSongEditor.Destinations(lists, song, target).Count == 0, "No move to same list");

        var contents = new List<TrackItem>();
        int writes = 0, refreshes = 0;
        var editor = new PlaylistSongEditor(
            p => Task.FromResult(contents.ToList()),
            (p, t, add) =>
            {
                writes++;
                Require(p == target && t == song && add, "Only add the selected track");
                contents.Add(t);
                return Task.FromResult(true);
            },
            (p, tracks) => { if (p == target && tracks.SequenceEqual([song])) refreshes++; });
        await editor.EditAsync(song, null, target);
        await editor.EditAsync(song, null, target);
        await editor.EditAsync(song, null, other);
        await editor.EditAsync(song, null, liked);
        Require(writes == 1 && refreshes == 2 && song.IsLiked && contents.SequenceEqual([song]),
            "No duplicate write, unlike or cross-source edit");
    }

    [STAThread]
    private static void CheckLyricTiming()
    {
        var qq = LrcParser.Parse("<QrcInfos><Lyric_1 LyricContent=\"[100,600]你(100,200) 好(300,400)\"/></QrcInfos>");
        Require(qq.Count == 1 && qq[0].Text == "你 好" && qq[0].Words[1] == new LyricWord(2, 1, 300, 400), "QRC timestamps");
        var ne = LrcParser.Parse("[2000,1300](2000,400,0)夜 (2400,900,0)空\n[3300,800](3300,800,0)🌙",
            "[00:02.00]night", "[00:02.00]ye kong");
        Require(ne.Count == 2 && ne[0].Text == "夜 空" && ne[0].Translation == "night" &&
            ne[0].Romanization == "ye kong" && ne[1].Words.Single().Length == 2, "YRC, translation and UTF16");
        Require(ReferenceEquals(LyricSweep.Create(ne, 5000, true), ne), "never replace native timing");
        var lrc = LrcParser.Parse("[00:01.00]日 🌅 cafe\u0301\n[00:03.00]文字");
        Require(ReferenceEquals(LyricSweep.Create(lrc, 4000, false), lrc), "line fallback disabled");
        var timed = LyricSweep.Create(lrc, 4000, true);
        Require(lrc[0].Words.Count == 0 && timed.Count == 2 && timed[0].Words.Count == 3 &&
            timed[0].Words[1].Length == 2 && timed[0].Words[2].Length == 5 &&
            timed[0].Words.All(w => w.StartMs + w.DurationMs <= 3000), "estimated timing, no cache pollution");
        Console.WriteLine("PASS QQ QRC, NetEase YRC and optional line sweep");
    }

    private static void Main()
    {
        CheckLyricTiming();
        CheckCollectAsync(MusicSource.QQ).GetAwaiter().GetResult();
        CheckCollectAsync(MusicSource.Netease).GetAwaiter().GetResult();
        Console.WriteLine("PASS offline QQ and Netease add-to-playlist checks");
        using var player = new AudioPlayerService();
        var songs = Enumerable.Range(1, 12).Select(i => new TrackItem
        {
            Id = i, Name = $"Track {i}", Source = MusicSource.Local
        }).ToArray();
        player.Mode = PlayMode.Shuffle;
        Require(player.GetNextTrack() == null && player.PeekNextTrack() == null, "Empty queue");
        player.SetQueueAndSelect(songs.Take(1), songs[0]);
        Require(player.GetNextTrack() == songs[0], "One song");

        for (int round = 0; round < 100; round++)
        {
            var initial = songs[round % songs.Length];
            player.SetQueueAndSelect(songs, initial);
            var visited = new HashSet<TrackItem> { initial };
            for (int i = 1; i < songs.Length; i++)
            {
                var expected = player.PeekNextTrack();
                Require(expected != null && expected == player.PeekNextTrack(), "Prefetch changed the next song");
                Require(player.GetNextTrack(manual: i % 2 == 0) == expected, "Manual and automatic picks diverged");
                Require(visited.Add(expected!), "Repeated song before the end of the shuffle cycle");
            }
            Require(player.PeekNextTrack() != player.CurrentTrack, "Repeated song at cycle boundary");
        }

        player.SetQueueAndSelect(songs, songs[5]);
        _ = player.PeekNextTrack();
        Require(player.InsertNext(songs[1]) && player.CurrentTrack == songs[5], "Moving an older song interrupted playback");
        Require(player.Queue.Count == songs.Length && player.PeekNextTrack() == songs[1], "Play next was ignored or duplicated");
        Require(player.GetNextTrack() == songs[1] && player.GetPreviousTrack() == songs[5], "Lost shuffle history");
        Require(player.GetNextTrack() == songs[1], "Cannot return to the last song");

        player.Mode = PlayMode.Sequential;
        player.SetQueueAndSelect(songs, songs[^1]);
        var other = new TrackItem { Id = songs[0].Id, Source = MusicSource.QQ, Name = "Other source" };
        player.AppendToQueue([songs[0], other, other]);
        Require(player.Queue.Count == songs.Length + 1 && player.GetNextTrack() == other, "Cross-source identity");
        Require(player.GetNextTrack() == songs[0], "Sequential wrap");
        player.Mode = PlayMode.SingleLoop;
        Require(player.GetNextTrack() == songs[0] && player.GetNextTrack(manual: true) == songs[1], "Single loop manual skip");
        player.ClearQueue();
        player.ClearQueue();
        Require(player.Queue.Count == 0 && player.CurrentTrack == null && !player.IsPlaying &&
            player.PeekNextTrack() == null && player.GetNextTrack() == null, "Clear including repeat and preload");
        Console.WriteLine("PASS 100 shuffle cycles, prefetch, play next, history, source identity, sequential and single loop");
    }
}
