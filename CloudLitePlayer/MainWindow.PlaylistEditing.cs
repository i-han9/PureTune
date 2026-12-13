using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Controls.Primitives;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private PlaylistItem? _editSource;
    private bool _editingPlaylist;

    private void TrackPlaylistMenu_RightClick(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is not DependencyObject node ||
            ItemsControl.ContainerFromElement(TracksListBox, node) is not ListBoxItem { DataContext: TrackItem track } row ||
            track.Source == MusicSource.Local) return;
        e.Handled = true;
        OpenAddToPlaylistPopup(row, track, PlacementMode.MousePoint);
    }

    private void OpenAddToPlaylistPopup(FrameworkElement anchor, TrackItem track, PlacementMode placement = PlacementMode.Bottom)
    {
        if (_editingPlaylist) { ShowToast("正在同步歌单，请稍候"); return; }
        if (track.Source == MusicSource.Local) { ShowToast("本地歌曲无法直接添加到云端歌单"); return; }
        if (track.Source != _activeSource) { ShowToast("请先切换到歌曲所属的音乐平台"); return; }
        if (track.Source == MusicSource.QQ ? !_qq.HasCookie : !_api.CurrentUser.IsLoggedIn)
        {
            ShowToast("请先登录音乐账号");
            return;
        }

        _pendingAddTrack = track;
        _editSource = _createdPlaylists.FirstOrDefault(p =>
            p.Source == track.Source && _activeViewKey == $"pl_{p.Id}" && PlaylistSongEditor.CanEdit(p)
            && _allTracksInView.Any(t => t.Id == track.Id && t.Source == track.Source));
        var targets = PlaylistSongEditor.Destinations(_createdPlaylists, track, _editSource);
        PlaylistEditOptions.Visibility = _editSource == null ? Visibility.Collapsed : Visibility.Visible;
        PlaylistCopy.IsChecked = true;
        PlaylistMove.IsEnabled = targets.Count > 0;
        AddToPlaylistSongText.Text = $"{track.Name} - {track.Artists}";
        AddToPlaylistList.ItemsSource = targets;
        AddToPlaylistEmptyText.Visibility = targets.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        AddToPlaylistPopup.PlacementTarget = anchor;
        AddToPlaylistPopup.Placement = placement;
        AddToPlaylistPopup.IsOpen = true;
    }

    private async void AddToPlaylistTarget_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: PlaylistItem target } || _pendingAddTrack is not { } song) return;
        if (PlaylistMove.IsChecked == true && _editSource != null)
        {
            if (!ConfirmEdit($"将《{song.Name}》从「{_editSource.Name}」移动到「{target.Name}」？")) return;
            await EditPlaylistSongAsync(song, _editSource, target);
        }
        else await EditPlaylistSongAsync(song, null, target);
    }

    private async void RemoveFromPlaylist_Click(object sender, RoutedEventArgs e)
    {
        if (_editSource == null || _pendingAddTrack is not { } song) return;
        if (ConfirmEdit($"从「{_editSource.Name}」移除《{song.Name}》？音频文件将保留。"))
            await EditPlaylistSongAsync(song, _editSource, null);
    }

    private bool ConfirmEdit(string message) =>
        MessageBox.Show(this, message, "编辑歌单", MessageBoxButton.YesNo, MessageBoxImage.Question,
            MessageBoxResult.No) == MessageBoxResult.Yes;

    private async Task EditPlaylistSongAsync(TrackItem song, PlaylistItem? from, PlaylistItem? to)
    {
        AddToPlaylistPopup.IsOpen = false;
        if (_editingPlaylist) return;
        _editingPlaylist = true;
        try
        {
            bool qq = song.Source == MusicSource.QQ;
            long userId = _api.CurrentUser.UserId;
            string account = _qq.PlaylistAccount;
            bool StillOwned(PlaylistItem list) => _activeSource == song.Source &&
                (qq ? _qq.HasCookie && _qq.PlaylistAccount == account : _api.CurrentUser.UserId == userId) &&
                _createdPlaylists.Any(p => p.Id == list.Id && p.Source == song.Source &&
                    p.ExternalKind == list.ExternalKind && p.ExternalId == list.ExternalId && p.IsMine);

            Task<List<TrackItem>> Read(PlaylistItem p) => qq
                ? _qq.GetPlaylistSongsAsync(p.ExternalId, p.ExternalKind, requireComplete: true, verifySongId: song.Id)
                : _api.GetPlaylistTracksAsync(p.Id, requireComplete: true);

            Task<bool> Write(PlaylistItem list, TrackItem track, bool add)
            {
                if (!StillOwned(list)) throw new InvalidOperationException();
                return qq ? _qq.ChangePlaylistSongAsync(list, track, add)
                    : _api.ChangePlaylistSongAsync(list.Id, track.Id, add);
            }

            var editor = new PlaylistSongEditor(Read, Write, (p, tracks) =>
            {
                if (!StillOwned(p)) throw new InvalidOperationException();
                ApplyPlaylistEdit(p, tracks);
            });
            ShowToast("正在同步歌单…");
            ShowToast(await editor.EditAsync(song, from, to));
        }
        finally { _editingPlaylist = false; }
    }

    private void ApplyPlaylistEdit(PlaylistItem playlist, List<TrackItem> tracks)
    {
        var key = $"pl_{playlist.Id}";
        _ = Task.Run(() => LocalCacheService.SavePlaylistTracks(key, tracks));
        if (playlist.Source != _activeSource) return;
        CachePlaylistInMemory(key, tracks);
        var current = _createdPlaylists.FirstOrDefault(p => p.Id == playlist.Id) ?? playlist;
        current.TrackCount = tracks.Count;
        SyncQqPlaylistCoverFromTracks(current, tracks, key);
        if (_activeViewKey == key)
        {
            // Retain search and scroll position. The running queue is independent.
            _playlistOpenGen++;
            var viewer = FindDescendant<ScrollViewer>(TracksListBox);
            double offset = viewer?.VerticalOffset ?? 0;
            if (viewer != null) _globalSmoothScrolls.Remove(viewer);
            SyncLikedFlags(tracks);
            SyncPlayingFlags(tracks);
            _allTracksInView = tracks;
            ApplyPlaylistFilter(PlaylistFilterBox.Text);
            viewer?.ScrollToVerticalOffset(offset);
            ViewSubtitleText.Text = $"共 {tracks.Count} 首歌曲";
            AppendTotalDurationToSubtitle(tracks);
        }
        SaveStartupCache();
    }
}
