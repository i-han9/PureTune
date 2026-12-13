using System.IO;
using System.Windows;
using System.Windows.Input;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private LocalLyricsMatcher? _localMatcher;
    private LocalLyricsMatcher Matcher => _localMatcher ??=
        new(_qq, _api, Path.Combine(AppPaths.DataDirectory, "LocalLyrics"));

    private CancellationTokenSource? _localLookup, _localPicker;
    private TrackItem? _localLyricsTrack;
    private string _localLyricsSource = "";

    private void SetLocalLyricsTarget(TrackItem? track)
    {
        _localLookup?.Cancel();
        _localPicker?.Cancel();
        LyricsMatchPopup.IsOpen = false;
        _localLyricsTrack = track is { IsLocal: true } ? track : null;
        LyricsMatchBtn.Visibility = _localLyricsTrack != null ? Visibility.Visible : Visibility.Collapsed;
        _localLyricsSource = "";
        LyricsMatchBtn.ToolTip = "为本地歌曲选择在线歌词";
    }

    private async Task MatchLocalLyricsAsync(TrackItem song, CancellationToken ct, bool reset = false)
    {
        _localLookup?.Cancel();
        using var request = CancellationTokenSource.CreateLinkedTokenSource(ct);
        _localLookup = request;
        var token = request.Token;
        var matcher = Matcher;
        var preferred = _activeSource;
        bool online = reset || _settings.AutoMatchLocalLyrics;
        try
        {
            if (_lyrics.Count == 0 && _isLyricsViewOpen)
                NoLyricsText.Text = online ? "正在匹配歌词…" : "正在读取歌词…";
            var result = await Task.Run(async () =>
            {
                if (reset) matcher.Reset(song);
                return await matcher.ResolveAsync(song, preferred, online, token);
            }, token);
            if (token.IsCancellationRequested || LyricTimingKey(song) != _lyricTimingTrackKey) return;
            ApplyLocalLyrics(song, result);
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("Lyrics", "Local lookup failed", ex);
            if (!token.IsCancellationRequested && LyricTimingKey(song) == _lyricTimingTrackKey)
            {
                if (_lyrics.Count == 0) ApplyLocalLyrics(song, LocalLyrics.Empty);
                if (reset) ShowToast("重新匹配失败，请稍后重试");
            }
        }
        finally { if (_localLookup == request) _localLookup = null; }
    }

    private void ApplyLocalLyrics(TrackItem track, LocalLyrics result)
    {
        _localLyricsSource = result.Source;
        LyricsMatchBtn.ToolTip = $"当前歌词：{result.Source}，点击更换版本";
        ApplyTrackLyrics(track, result.Lines);
    }

    private void AutoMatchLocalLyrics_Changed(object sender, RoutedEventArgs e)
    {
        if (_initializingSettings) return;
        _settings.AutoMatchLocalLyrics = ChkAutoMatchLocalLyrics.IsChecked == true;
        AppSettingsService.SaveAsync(_settings);
        if (_localLyricsTrack is { } track)
            _ = MatchLocalLyricsAsync(track, CancellationToken.None);
    }

    private void LyricsMatch_Click(object sender, RoutedEventArgs e)
    {
        if (_localLyricsTrack is not { } song) return;
        MatchQuery.Text = LocalLyricsMatcher.Query(song);
        SetMatchProvider(_activeSource);
        MatchStatus.Text = "当前歌词 · " + (_localLyricsSource.Length == 0 ? "正在读取" : _localLyricsSource);
        MatchResults.ItemsSource = null;
        _idleHideTimer.Stop();
        LyricsMatchPopup.IsOpen = true;
        MatchQuery.Focus();
        MatchQuery.SelectAll();
    }

    private void SetMatchProvider(MusicSource source)
    {
        MatchProvider.Tag = source;
        MatchProvider.Content = source == MusicSource.QQ ? "QQ 音乐 ⇄" : "网易云 ⇄";
    }

    private void MatchProvider_Click(object sender, RoutedEventArgs e)
    {
        SetMatchProvider((MusicSource)MatchProvider.Tag == MusicSource.QQ ? MusicSource.Netease : MusicSource.QQ);
        MatchSearch_Click(sender, e);
    }

    private void LyricsMatch_Closed(object sender, EventArgs e)
    {
        _localPicker?.Cancel();
        MatchResults.ItemsSource = null;
        if (_isLyricsViewOpen) SyncImmersiveAutoHideTimer();
    }

    private void MatchPopup_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) LyricsMatchPopup.IsOpen = false;
        else if (e.Key == Key.Enter && MatchQuery.IsKeyboardFocusWithin) MatchSearch_Click(sender, e);
        else return;
        e.Handled = true;
    }

    private async void MatchSearch_Click(object sender, RoutedEventArgs e)
    {
        string query = MatchQuery.Text.Trim();
        if (query.Length == 0) { MatchStatus.Text = "请输入歌名和歌手"; return; }
        _localPicker?.Cancel();
        using var request = _localPicker = new CancellationTokenSource();
        MatchStatus.Text = "正在搜索…";
        MatchResults.ItemsSource = null;
        try
        {
            var source = (MusicSource)MatchProvider.Tag;
            var songs = await Matcher.SearchAsync(query, source, request.Token);
            if (request.IsCancellationRequested) return;
            MatchResults.ItemsSource = songs;
            MatchStatus.Text = songs.Count > 0 ? "选择对应版本的歌词，音频仍播放本地文件" : "未取得结果，请修改关键词或更换音源";
        }
        catch (OperationCanceledException) { }
        catch (Exception) { if (!request.IsCancellationRequested) MatchStatus.Text = "搜索失败，请重试"; }
        finally { if (request == _localPicker) _localPicker = null; }
    }

    private async void MatchSelect_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: TrackItem online } || _localLyricsTrack is not { } song) return;
        _localPicker?.Cancel();
        using var request = _localPicker = new CancellationTokenSource();
        var token = request.Token;
        var matcher = Matcher;
        MatchStatus.Text = "正在获取歌词…";
        try
        {
            var result = await matcher.FetchAsync(online, true, token);
            if (token.IsCancellationRequested || LyricTimingKey(song) != _lyricTimingTrackKey) return;
            if (result.Lines.Count == 0) { MatchStatus.Text = "未取得此版本的歌词，请选择其他版本"; return; }
            _localLookup?.Cancel();
            bool saved = await Task.Run(() => matcher.Save(song, result, token), token);
            if (token.IsCancellationRequested || LyricTimingKey(song) != _lyricTimingTrackKey) return;
            ApplyLocalLyrics(song, result);
            LyricsMatchPopup.IsOpen = false;
            ShowToast(saved ? "已为本曲记住歌词版本" : "已应用歌词，本次未能保存");
        }
        catch (OperationCanceledException) { }
        catch (Exception) { if (!token.IsCancellationRequested) MatchStatus.Text = "读取失败，请重试"; }
        finally { if (request == _localPicker) _localPicker = null; }
    }

    private void MatchReset_Click(object sender, RoutedEventArgs e)
    {
        LyricsMatchPopup.IsOpen = false;
        if (_localLyricsTrack is { } song) _ = MatchLocalLyricsAsync(song, CancellationToken.None, reset: true);
    }
}
