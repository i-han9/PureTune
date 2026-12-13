using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private readonly DispatcherTimer _lyricReturnTimer = new() { Interval = TimeSpan.FromSeconds(3.5) };
    private bool _browsingLyrics;
    private Point? _lyricPress;
    private double _lyricDragOffset;

    private double LyricDepth(int distance) =>
        _browsingLyrics || !_settings.EnableLyricBlur || _settings.UltraLowMemoryMode
            ? 0.0 : distance switch { 0 => 0.0, 1 => 1.5, _ => 3.2 };

    private void RefreshLyricDepth()
    {
        for (int i = 0; i < _lyrics.Count; i++)
            _lyrics[i].BlurRadius = LyricDepth(_activeLyricIndex < 0 ? 99 : Math.Abs(i - _activeLyricIndex));
    }

    private void BeginLyricBrowse()
    {
        if (!_browsingLyrics)
        {
            _browsingLyrics = true;
            RefreshLyricDepth();
        }
        _lyricReturnTimer.Stop();
        if (!LyricsScrollViewer.IsMouseCaptured) _lyricReturnTimer.Start();
    }

    private void EndLyricBrowse(bool recenter)
    {
        _lyricPress = null;
        bool returning = _browsingLyrics;
        _browsingLyrics = false;
        if (LyricsScrollViewer.IsMouseCaptured) LyricsScrollViewer.ReleaseMouseCapture();
        _lyricReturnTimer.Stop();
        if (returning) RefreshLyricDepth();
        if (!recenter || !returning || !_isLyricsViewOpen || !_lyricsBound) return;
        _globalSmoothScrolls.Remove(LyricsScrollViewer);
        StopSmoothScroll();
        if (_activeLyricIndex >= 0) ScrollLyricToCenter(_activeLyricIndex);
        else LyricsScrollViewer.ScrollToTop();
    }

    private void LyricsDragStart(object sender, MouseButtonEventArgs e) =>
        _lyricPress = e.GetPosition(LyricsScrollViewer);

    private void LyricsDragMove(object sender, MouseEventArgs e)
    {
        if (_lyricPress is not Point down || e.LeftButton != MouseButtonState.Pressed) return;
        e.Handled = DragLyricsBy(e.GetPosition(LyricsScrollViewer).Y - down.Y);
    }

    private bool DragLyricsBy(double travel)
    {
        if (!LyricsScrollViewer.IsMouseCaptured)
        {
            if (Math.Abs(travel) < SystemParameters.MinimumVerticalDragDistance ||
                !LyricsScrollViewer.CaptureMouse()) return false;
            _globalSmoothScrolls.Remove(LyricsScrollViewer);
            _lyricDragOffset = LyricsScrollViewer.VerticalOffset - LyricsScrollTranslate.Y;
            StopSmoothScroll();
            BeginLyricBrowse();
        }
        LyricsScrollViewer.ScrollToVerticalOffset(_lyricDragOffset - travel);
        return true;
    }

    private void LyricsDragEnd(object sender, MouseButtonEventArgs e)
    {
        _lyricPress = null;
        if (!LyricsScrollViewer.IsMouseCaptured) return;
        e.Handled = true; // A drag must not also seek to the row under the pointer.
        LyricsScrollViewer.ReleaseMouseCapture();
    }

    private void LyricsDragLost(object sender, MouseEventArgs e)
    {
        if (e.OriginalSource != LyricsScrollViewer) return;
        _lyricPress = null;
        if (_browsingLyrics) _lyricReturnTimer.Start();
    }
}