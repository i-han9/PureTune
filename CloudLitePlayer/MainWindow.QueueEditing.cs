using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private int _pressedQueueRow = -1;
    private Point _queuePressPoint;
    private (int Index, TrackItem Track, IReadOnlyList<TrackItem> Queue)? _queueDrag;
    private long _lastQueueScroll;

    private int QueueRowAt(Point point)
    {
        var hit = QueueListBox.InputHitTest(point) as DependencyObject;
        if (hit == null || ItemsControl.ContainerFromElement(QueueListBox, hit) is not ListBoxItem row)
            return -1;
        return QueueListBox.ItemContainerGenerator.IndexFromContainer(row);
    }

    private void QueueListBox_PreviewMouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        _queuePressPoint = e.GetPosition(QueueListBox);
        _pressedQueueRow = IsClickInsideButton(e.OriginalSource as DependencyObject) ? -1 : QueueRowAt(_queuePressPoint);
    }

    private void QueueListBox_PreviewMouseMove(object sender, MouseEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed) { _pressedQueueRow = -1; return; }
        int index = _pressedQueueRow;
        if (index < 0 || index >= _player.Queue.Count || _player.Queue.Count < 2) return;
        var delta = e.GetPosition(QueueListBox) - _queuePressPoint;
        if (Math.Abs(delta.X) < SystemParameters.MinimumHorizontalDragDistance &&
            Math.Abs(delta.Y) < SystemParameters.MinimumVerticalDragDistance) return;

        e.Handled = true;
        _pressedQueueRow = -1;
        _queueDrag = (index, _player.Queue[index], _player.Queue);
        try
        {
            // 只传递拖动标志，不把歌曲信息传给其他应用。
            DragDrop.DoDragDrop(QueueListBox, new DataObject("PureTune.QueueRow", true), DragDropEffects.Move);
        }
        finally
        {
            _queueDrag = null;
            QueueListBox.SelectedItem = _player.CurrentTrack;
        }
    }

    private void QueueListBox_DragOver(object sender, DragEventArgs e)
    {
        e.Handled = true;
        e.Effects = DragDropEffects.None;
        if (_queueDrag == null) return;
        var point = e.GetPosition(QueueListBox);
        if ((point.Y < 28 || point.Y > QueueListBox.ActualHeight - 28) &&
            Environment.TickCount64 - _lastQueueScroll >= 60 &&
            FindDescendant<ScrollViewer>(QueueListBox) is { } viewer)
        {
            _lastQueueScroll = Environment.TickCount64;
            viewer.ScrollToVerticalOffset(viewer.VerticalOffset + (point.Y < 28 ? -54 : 54));
        }
        int target = QueueRowAt(point);
        if (target < 0) return;
        QueueListBox.SelectedIndex = target;
        e.Effects = DragDropEffects.Move;
    }

    private void QueueListBox_Drop(object sender, DragEventArgs e)
    {
        e.Handled = true;
        e.Effects = DragDropEffects.None;
        if (_queueDrag is not { } drag || !ReferenceEquals(drag.Queue, _player.Queue) ||
            drag.Index >= drag.Queue.Count || !ReferenceEquals(drag.Track, drag.Queue[drag.Index])) return;
        if (!_player.MoveQueuedTrack(drag.Index, QueueRowAt(e.GetPosition(QueueListBox)))) return;
        e.Effects = DragDropEffects.Move;
        QueueEdited();
    }

    private void QueueEdited()
    {
        if (_isQueueOpen) RefreshQueueRows(scrollToCurrent: false);
        // 中间两行互换不会改变队首、队尾和数量，必须绕过快照去重。
        if (_player.CurrentTrack is { } current) SaveLastQueueIfChanged(current.Id, force: true);
    }

    private void ClearQueueBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_player.Queue.Count == 0) return;
        if (MessageBox.Show(this, "清空待播清单并停止播放？歌单和最近播放记录将保留。",
                "清空待播清单", MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel)
            == MessageBoxResult.OK)
            ClearPlaybackQueue();
    }

    private void ClearPlaybackQueue()
    {
        ++_transportRevision;
        _playTrackCts?.Cancel();
        _reconnectCts?.Cancel();
        _qualityChangeCts?.Cancel();
        _pendingResumeTrack = null;
        _pendingResumeSeconds = 0;
        _isRoamingMode = false;
        ResetHeartbeat();
        _player.ClearQueue();
        if (_player.Mode == PlayMode.Heartbeat) RestoreGlobalMode();
        if (_sleepTarget != null) SetSleep(0);
        ResetPlaytimeSession(null);
        _queueSourceName = _lastSavedQueueKey = string.Empty;
        _settings.QueueCleared = true;
        _settings.LastTrack = null;
        _settings.LastPositionSeconds = 0;
        _queueWriter.Post(AppSettingsService.ClearLastQueue);
        SaveLastPlaybackState(saveToDisk: true);
        SaveStartupCache();

        _lastUiTrack = null;
        EndLyricBrowse(false);
        if (_lyricsBound) UnbindMainLyrics();
        _lyrics = [];
        _breaks = [];
        _activeLyricIndex = _desktopLyricIndex = -1;
        BreathDots.Visibility = LyricsTranslationBtn.Visibility = LyricsRomajiBtn.Visibility = Visibility.Collapsed;
        ClearChorusMarker();
        MiniTitleText.Text = BigTitleText.Text = "未播放音乐";
        MiniCoverImage.Source = BigCoverImage.Source = BigCoverPrevImage.Source = null;
        MiniArtistPlaceholder.Visibility = Visibility.Visible;
        MiniArtistsControl.ItemsSource = BigArtistsControl.ItemsSource = null;
        BigAlbumSeparator.Visibility = BigAlbumText.Visibility = Visibility.Collapsed;
        CurrentTimeText.Text = TotalTimeText.Text = BigCurrentTimeText.Text = BigTotalTimeText.Text = FormatTime(TimeSpan.Zero);
        _currentProgressRatio = 0;
        UpdateProgressBarVisuals(0);
        var empty = new TrackItem { Name = "未播放音乐" };
        _taskbarPreview.SetTrack(empty);
        _desktopLyricsWindow?.SetLyricsList([], empty);
        _desktopLyricsWindow?.UpdateActiveLine(-1, null);
        _smtc?.UpdateMetadata(empty.Name, "", "");
        _smtc?.UpdateTimeline(TimeSpan.Zero, TimeSpan.Zero);
        UpdateBigLikeVisual(null);
        UpdateQualityBadgeTexts();
        SyncPlayingFlags(_allTracksInView);
        Title = "PureTune";
        RefreshQueueList();
        ShowToast("待播清单已清空");
    }
}
