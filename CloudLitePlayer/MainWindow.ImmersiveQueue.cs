using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Animation;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private bool _coverQueueOpen;
    private int _coverQueueGeneration;

    private void CoverQueue_Click(object sender, RoutedEventArgs e) =>
        SetCoverQueue(!_coverQueueOpen, animate: true);

    private void SetCoverQueue(bool open, bool animate)
    {
        if (_coverQueueOpen == open) return;
        _coverQueueOpen = open;
        int generation = ++_coverQueueGeneration;
        if (open)
        {
            if (_isCoverFocusMode) SetCoverFocusMode(false, animate);
            SetImmersiveIdleState(false);
            _idleHideTimer.Stop();
            CoverQueuePanel.Visibility = Visibility.Visible;
            RefreshCoverQueue();
        }
        ImmersiveTrackInfoPanel.IsHitTestVisible = !open;
        Tween(ImmersiveTrackInfoPanel, OpacityProperty, open ? 0 : 1);
        CoverQueuePanel.IsHitTestVisible = open;
        CoverQueueButton.ToolTip = open ? "收起播放列表" : "展开播放列表";
        CoverQueueButton.Background = open ? BrushGlassPillOnBg : Brushes.Transparent;
        BigCoverContainer.ToolTip = open ? "收起播放列表" : "点击放大居中封面 / 切换歌词显示";
        SyncCoverQueueSize();
        if (open) Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, SyncCoverQueueSize);
        Tween(CoverQueueScale, ScaleTransform.ScaleXProperty, open ? 0.19 : 1);
        Tween(CoverQueueScale, ScaleTransform.ScaleYProperty, open ? 0.19 : 1);
        Tween(CoverQueueOffset, TranslateTransform.XProperty, open ? 13 : 0);
        Tween(CoverQueueOffset, TranslateTransform.YProperty, open ? 12 : 0);
        Tween(CoverQueueSlide, TranslateTransform.YProperty, open ? 0 : 15);
        Tween(CoverQueuePanel, OpacityProperty, open ? 1 : 0, () =>
        {
            if (generation != _coverQueueGeneration || _coverQueueOpen) return;
            CoverQueuePanel.Visibility = Visibility.Collapsed;
        });
        if (!open && _isLyricsViewOpen) SyncImmersiveAutoHideTimer();

        void Tween(DependencyObject target, DependencyProperty property, double value, Action? completed = null)
        {
            double from = (double)target.GetValue(property);
            target.SetValue(property, value);
            DoubleAnimation? move = null;
            if (animate)
            {
                move = new DoubleAnimation(from, value, TimeSpan.FromMilliseconds(open ? 360 : 290))
                { EasingFunction = SharedEaseOutCubic, FillBehavior = FillBehavior.Stop };
                Timeline.SetDesiredFrameRate(move, EffectiveAnimationFps);
                if (completed != null) move.Completed += (_, _) => completed();
            }
            if (target is Animatable transform) transform.BeginAnimation(property, move);
            else ((UIElement)target).BeginAnimation(property, move);
            if (!animate) completed?.Invoke();
        }
    }

    private void SyncCoverQueueSize()
    {
        if (!_coverQueueOpen) return;
        double size = BigCoverContainer.Width;
        // The queue borrows the space normally occupied by the track credits.
        double extension = Math.Max(0, ImmersiveControlsPanel.Margin.Top + ImmersiveTrackInfoPanel.ActualHeight - 2);
        CoverQueuePanel.Margin = new Thickness(0, 0, 0, -extension);
        CoverQueueClip.Rect = new Rect(0, 0, size, size + extension);
        CoverQueueHeaderRow.Height = new GridLength(size * 0.19);
        CoverQueueCoverColumn.Width = new GridLength(size * 0.19);
    }

    private void RefreshCoverQueue(bool queueChanged = false)
    {
        if (!_coverQueueOpen)
        {
            // 反复展开时复用可见行。队列已变化或离开歌词页时才解除绑定。
            if (queueChanged && CoverQueueList?.ItemsSource != null) CoverQueueList.ItemsSource = null;
            return;
        }
        var current = _player.CurrentTrack;
        bool scrollToCurrent = !ReferenceEquals(CoverQueueList.SelectedItem, current)
            || !ReferenceEquals(CoverQueueList.ItemsSource, _player.Queue);
        if (!ReferenceEquals(CoverQueueList.ItemsSource, _player.Queue))
            CoverQueueList.ItemsSource = _player.Queue;
        else if (queueChanged) CoverQueueList.Items.Refresh();
        CoverClearButton.IsEnabled = _player.Queue.Count > 0;
        CoverQueueCount.Text = $"{_player.Queue.Count} 首";
        CoverQueueEmpty.Visibility = _player.Queue.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        CoverQueueArtist.Text = current?.Artists ?? "";
        CoverQueueList.SelectedItem = current;
        if (current == null || !scrollToCurrent) return;
        if (FindDescendant<ScrollViewer>(CoverQueueList) is { } scroll) _globalSmoothScrolls.Remove(scroll);
        CoverQueueList.ScrollIntoView(current);
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, () =>
        {
            if (!_coverQueueOpen || !ReferenceEquals(current, _player.CurrentTrack)) return;
            var viewer = FindDescendant<ScrollViewer>(CoverQueueList);
            if (viewer != null && CoverQueueList.ItemContainerGenerator.ContainerFromItem(current) is FrameworkElement row)
                viewer.ScrollToVerticalOffset(viewer.VerticalOffset + row.TranslatePoint(new Point(), viewer).Y);
        });
    }

    private async void CoverQueueTrack_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { DataContext: TrackItem track }) return;
        if (!ReferenceEquals(_player.CurrentTrack, track)) await PlayTrackAsync(track);
        else if (!_player.IsPlaying) PlayPauseBtn_Click(sender, e);
    }
}
