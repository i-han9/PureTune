using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private string? _lyricTimingTrackKey;
    private TimeSpan _lyricOffset;
    private TimeSpan LyricPlaybackPosition => _pendingResumeTrack != null
        ? TimeSpan.FromSeconds(_pendingResumeSeconds) : _player.Position;

    private static string? LyricTimingKey(TrackItem track)
    {
        if (track.Source == MusicSource.QQ && !string.IsNullOrWhiteSpace(track.ExternalId))
            return $"QQ:mid:{track.ExternalId}";
        return track.Id == 0 ? null : FormattableString.Invariant($"{track.Source}:id:{track.Id}");
    }

    private void LyricTimingButton_Click(object sender, RoutedEventArgs e)
    {
        SyncLyricTimingControls();
        LyricTimingPopup.IsOpen = true;
        _idleHideTimer.Stop();
    }

    private void LyricTimingPopup_Closed(object sender, EventArgs e)
    {
        if (_isLyricsViewOpen) SyncImmersiveAutoHideTimer();
    }

    private void TimingMenu_PreviewKeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key != System.Windows.Input.Key.Escape) return;
        LyricTimingPopup.IsOpen = false;
        e.Handled = true;
    }

    // Saved offsets describe cue timestamps. The arrow controls describe the
    // lyric playhead, the inverse convention.
    private static string FormatLyricOffset(long steps) =>
        (-steps / 10d).ToString("+0.0;-0.0;0.0", CultureInfo.InvariantCulture) + " 秒";

    private int SongLyricSteps => _lyricTimingTrackKey is { } key
        ? _settings.SongLyricOffsetSteps.GetValueOrDefault(key) : 0;

    private void SyncLyricTimingControls()
    {
        _settings.SongLyricOffsetSteps ??= [];
        int song = Math.Clamp(SongLyricSteps, -600, 600);
        int global = Math.Clamp(_settings.GlobalLyricOffsetSteps, -600, 600);
        long total = (long)global + song;
        _lyricOffset = TimeSpan.FromMilliseconds(total * 100L);
        PopupGlobalLyricTimingValue.Content = FormatLyricOffset(global);
        LyricTimingTotal.Text = $"合计 {FormatLyricOffset(total)}";
        LyricTimingButton.ToolTip = $"歌词校时 · {LyricTimingTotal.Text}";
        SongLyricTimingControls.IsEnabled = _lyricTimingTrackKey != null;
        SongLyricTimingValue.Content = FormatLyricOffset(song);
        SongLyricTimingValue.ToolTip = $"全局 {FormatLyricOffset(global)}，合计 {FormatLyricOffset(total)}。点击重置本曲。";
    }

    private static int AdjustLyricSteps(int steps, object sender) => ((Button)sender).Tag switch
    {
        "-1" => Math.Min(steps + 1, 600),
        "1" => Math.Max(steps - 1, -600),
        _ => 0
    };

    private void SongLyricTiming_Click(object sender, RoutedEventArgs e)
    {
        if (_lyricTimingTrackKey is not { } key) return;
        int steps = AdjustLyricSteps(SongLyricSteps, sender);
        if (steps == 0) _settings.SongLyricOffsetSteps.Remove(key);
        else _settings.SongLyricOffsetSteps[key] = steps;
        ApplyLyricTimingChange();
    }

    private void GlobalLyricTiming_Click(object sender, RoutedEventArgs e)
    {
        _settings.GlobalLyricOffsetSteps = AdjustLyricSteps(_settings.GlobalLyricOffsetSteps, sender);
        ApplyLyricTimingChange();
    }

    private void ApplyLyricTimingChange()
    {
        SyncLyricTimingControls();
        var position = LyricPlaybackPosition;
        if (_isLyricsViewOpen) UpdateActiveLyric(position);
        UpdateDesktopLyricPosition(position);
        AppSettingsService.SaveAsync(_settings);
    }

    // Positive offsets delay the entire lyric sheet on the audio timeline.
    private TimeSpan LyricAudioTime(LyricLine line) => line.Time + _lyricOffset;

    // Keep the rolling lead-in when there is space between lines, but never
    // take focus away from the final word while its highlight is still moving.
}
