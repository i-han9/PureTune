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
        if (!recenter || !returning || !_isLyricsViewOpen || !_lyricsBound) return;
        RefreshLyricDepth();
        ScrollLyricToCenter(Math.Max(0, _activeLyricIndex));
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
            CancelWheelScroll(LyricsScrollViewer);
            _lyricDragOffset = InterruptLyricFollow();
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
