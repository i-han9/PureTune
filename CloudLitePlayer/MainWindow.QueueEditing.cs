using System.Windows;
using System.Windows.Controls;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private int _queueResetGeneration;
    private int _queueWriteRevision;
    private readonly object _queueWriteLock = new();

    private void QueueMutationCompleted()
    {
        if (_isQueueOpen) RefreshQueueList();
        if (_player.CurrentTrack is { } current)
            SaveLastQueueIfChanged(current.Id, force: true);
    }

    private void QueueClear_Click(object sender, RoutedEventArgs e)
    {
        if (_player.Queue.Count == 0) return;
        ClearQueuePrompt.PlacementTarget = (Button)sender;
        ClearQueuePrompt.IsOpen = true;
    }

    private void CancelClearQueue_Click(object sender, RoutedEventArgs e) => ClearQueuePrompt.IsOpen = false;

    private void ConfirmClearQueue_Click(object sender, RoutedEventArgs e)
    {
        ClearQueuePrompt.IsOpen = false;
        if (_player.Queue.Count == 0) return;
        ClearPlaybackQueue();
        ShowToast("待播清单已清空");
    }

    private void ClearPlaybackQueue()
    {
        ++_transportRevision;
        ++_queueResetGeneration;
        Interlocked.Increment(ref _queueWriteRevision);
        _settings.QueueCleared = true;
        _playTrackCts?.Cancel();
        _reconnectCts?.Cancel();
        _qualityChangeCts?.Cancel();
        _pendingResumeTrack = null;
        _pendingResumeSeconds = 0;
        _isRoamingMode = _isHeartbeatQueueActive = false;
        _player.ClearQueue();
        _queueSourceName = string.Empty;
        _settings.LastTrack = null;
        _settings.LastPositionSeconds = 0;
        _lastSavedQueueKey = string.Empty;
        _lastUiTrack = null;
        _lyricTimingTrackKey = null;
        SyncLyricTimingControls();
        EndLyricBrowse(recenter: false);
        _lyrics = [];
        _lyricsBound = false;
        BindLyricsToVisualTree();
        SyncDesktopLyricsContent(reloadList: true);
        MiniTitleText.Text = BigTitleText.Text = "未播放音乐";
        MiniCoverImage.Source = BigCoverImage.Source = BigCoverPrevImage.Source = null;
        MiniArtistPlaceholder.Visibility = Visibility.Visible;
        MiniArtistsControl.ItemsSource = BigArtistsControl.ItemsSource = null;
        BigAlbumSeparator.Visibility = BigAlbumText.Visibility = Visibility.Collapsed;
        _taskbarPreview.SetTrack(new TrackItem { Name = "未播放音乐" });
        UpdateBigLikeVisual(null);
        SyncPlayingFlags(_allTracksInView);
        QueueMutationCompleted();
        Title = "PureTune";
        lock (_queueWriteLock) AppSettingsService.ClearLastQueue();
        SaveLastPlaybackState(saveToDisk: true);
        SaveStartupCache();
    }
}
