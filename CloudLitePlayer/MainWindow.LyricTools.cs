using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private int _lyricRequestVersion;
    private TrackItem? _lyricTrack;
    private List<LyricLine> _originalLyrics = [];
    private CancellationTokenSource? _lyricLookup;
    private string? LyricKey => _lyricTrack == null ? null : LyricTools.Key(_lyricTrack);
    private int SongLyricSteps => LyricKey is { } key ? _settings.SongLyricOffsetSteps.GetValueOrDefault(key) : 0;

    private Task<List<LyricLine>> ReadMatchAsync(LyricMatch match, CancellationToken ct) =>
        match.Source == MusicSource.QQ
            ? _qq.GetLyricsAsync(match.ExternalId, match.Id < 0 ? -match.Id : 0, ct)
            : _api.GetLyricsAsync(match.Id, ct);

    private async Task<List<LyricLine>> ResolveLyricsAsync(TrackItem track, CancellationToken ct)
    {
        if (LyricTools.Key(track) is { } key && _settings.LyricMatches.GetValueOrDefault(key) is { } match)
        {
            var chosen = await ReadMatchAsync(match, ct);
            if (chosen.Count > 0) return chosen;
        }
        ct.ThrowIfCancellationRequested();
        if (track.Source == MusicSource.Local)
        {
            var sidecar = await Task.Run(() => LocalMusicService.TryLoadLocalLyrics(track.ExternalId), ct);
            return await LyricTools.LocalAsync(track, sidecar, _settings.MatchLocalLyricsOnline,
                _api.GetLyricsAsync, _api.SearchSongsAsync, ct);
        }
        if (track.Source == MusicSource.QQ)
            return await _qq.GetLyricsAsync(track.ExternalId, track.Id < 0 ? -track.Id : 0, ct);
        return track.CloudSongId > 0
            ? await CloudLyrics.ResolveAsync(track, _api.GetLyricsAsync, _api.SearchSongsAsync, ct)
            : await _api.GetLyricsAsync(track.Id, ct);
    }

    private void RefreshLyricTools()
    {
        static string Seconds(int steps) => $"{steps / 10.0:+0.0;-0.0;0.0} 秒";
        int global = LyricTools.Clamp(_settings.GlobalLyricOffsetSteps);
        int song = LyricTools.Clamp(SongLyricSteps);
        GlobalOffset.Content = Seconds(global);
        SongOffset.Content = Seconds(song);
        SongOffsetPanel.IsEnabled = LyricKey != null;
        LyricTotal.Text = $"合计 {Seconds(global + song)} · 点击右侧数值重置";
        LyricSelection.Text = LyricKey is { } key && _settings.LyricMatches.GetValueOrDefault(key) is { } chosen
            ? $"已指定 · {chosen.Name} — {chosen.Artists}" : "当前使用默认歌词";
    }

    private void OpenLyricTools(object sender, RoutedEventArgs e)
    {
        if (_lyricTrack is not { } track) return;
        RefreshLyricTools();
        LyricQuery.Text = $"{track.Name} {(track.Artists == "本地音乐" ? "" : track.Artists)}".Trim();
        LyricPlatform.SelectedIndex = track.Source == MusicSource.QQ ? 1 : 0;
        AutoLocalLyrics.IsChecked = _settings.MatchLocalLyricsOnline;
        LyricMatchStatus.Text = "选择搜索结果后，仅替换本曲歌词。";
        LyricToolsPopup.IsOpen = true;
        SyncImmersiveAutoHideTimer();
    }

    private void CloseLyricTools(object? sender, EventArgs e)
    {
        _lyricLookup?.Cancel();
        LyricCandidates.ItemsSource = null;
        SyncImmersiveAutoHideTimer();
    }

    private void LyricTools_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) LyricToolsPopup.IsOpen = false;
        else if (e.Key == Key.Enter && LyricQuery.IsKeyboardFocused) SearchLyrics_Click(sender, e);
        else return;
        e.Handled = true;
    }

    private static int AdjustSteps(int steps, object sender) => ((Button)sender).Tag switch
    {
        "1" => LyricTools.Clamp(LyricTools.Clamp(steps) + 1),
        "-1" => LyricTools.Clamp(LyricTools.Clamp(steps) - 1),
        _ => 0
    };

    private void Offset_Click(object sender, RoutedEventArgs e)
    {
        _settings.GlobalLyricOffsetSteps = AdjustSteps(_settings.GlobalLyricOffsetSteps, sender);
        ApplyOffsets();
    }

    private void SongOffset_Click(object sender, RoutedEventArgs e)
    {
        if (LyricKey is not { } key) return;
        int song = AdjustSteps(SongLyricSteps, sender);
        if (song == 0) _settings.SongLyricOffsetSteps.Remove(key);
        else _settings.SongLyricOffsetSteps[key] = song;
        ApplyOffsets();
    }

    private void ApplyOffsets()
    {
        RefreshLyricTools();
        if (_originalLyrics.Count > 0) ApplyLyricSheet();
        AppSettingsService.SaveAsync(_settings);
    }

    // 每次选择、切歌或关窗都废弃旧请求，防止延迟结果覆盖新选择。
    private async Task LookupAsync(Func<CancellationToken, Task> action)
    {
        _lyricLookup?.Cancel();
        using var request = _lyricLookup = new CancellationTokenSource();
        try { await action(request.Token); }
        catch (Exception)
        {
            if (!request.IsCancellationRequested) LyricMatchStatus.Text = "读取失败，请稍后重试。";
        }
        finally { if (_lyricLookup == request) _lyricLookup = null; }
    }

    private async void SearchLyrics_Click(object sender, RoutedEventArgs e)
    {
        var query = LyricQuery.Text.Trim();
        if (query.Length == 0) return;
        LyricCandidates.ItemsSource = null;
        LyricMatchStatus.Text = "正在搜索…";
        await LookupAsync(async ct =>
        {
            var matches = LyricPlatform.SelectedIndex == 1
                ? await _qq.SearchSongsAsync(query, 12, ct) : await _api.SearchSongsAsync(query, 12, ct);
            ct.ThrowIfCancellationRequested();
            LyricCandidates.ItemsSource = matches;
            LyricMatchStatus.Text = matches.Count == 0 ? "没有匹配结果。" : "点击一项应用歌词，音源保持不变。";
        });
    }

    private async void ChooseLyrics_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { DataContext: TrackItem song } || LyricKey is not { } key) return;
        var match = new LyricMatch(song.Source, song.Id, song.ExternalId, song.Name, song.Artists);
        LyricMatchStatus.Text = "正在读取歌词…";
        await LookupAsync(async ct =>
        {
            var lyrics = await ReadMatchAsync(match, ct);
            ct.ThrowIfCancellationRequested();
            if (key != LyricKey) return;
            if (lyrics.Count == 0)
            {
                LyricMatchStatus.Text = "此版本没有歌词，已保留原来的歌词。";
                return;
            }
            ++_lyricRequestVersion;
            _settings.LyricMatches[key] = match;
            _originalLyrics = lyrics;
            ApplyLyricSheet();
            AppSettingsService.SaveAsync(_settings);
            RefreshLyricTools();
            LyricMatchStatus.Text = "已更新，切歌后仍会记住此项。";
        });
    }

    private async Task ReloadSelectionAsync(TrackItem track)
    {
        // 修改已经保存。关闭面板只取消搜索，不能中断正在恢复的默认歌词。
        _lyricLookup?.Cancel();
        try { await LoadLyricsAsync(track, _playTrackCts?.Token ?? CancellationToken.None); }
        catch (OperationCanceledException) { }
        catch (Exception) { if (track == _lyricTrack) ShowToast("读取歌词失败，请稍后重试。"); }
    }

    private async void RestoreLyrics_Click(object sender, RoutedEventArgs e)
    {
        if (_lyricTrack is not { } track || LyricKey is not { } key) return;
        _settings.LyricMatches.Remove(key);
        AppSettingsService.SaveAsync(_settings);
        RefreshLyricTools();
        LyricMatchStatus.Text = "已恢复默认匹配。";
        await ReloadSelectionAsync(track);
    }

    private async void AutoLocalLyrics_Click(object sender, RoutedEventArgs e)
    {
        _settings.MatchLocalLyricsOnline = AutoLocalLyrics.IsChecked == true;
        AppSettingsService.SaveAsync(_settings);
        if (_lyricTrack is { Source: MusicSource.Local } track)
            await ReloadSelectionAsync(track);
    }
}
