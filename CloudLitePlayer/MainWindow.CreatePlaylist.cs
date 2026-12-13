using CloudLitePlayer.Models;
using System.Windows;
using System.Windows.Input;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private bool _creatingPlaylist;
    private MusicSource _creationSource;

    private void NewPlaylist_Click(object sender, RoutedEventArgs e)
    {
        if (_creatingPlaylist) return;
        if (CreatePlaylistEditor.IsVisible) { CreatePlaylistEditor.Visibility = Visibility.Collapsed; return; }
        if (_activeSource == MusicSource.QQ ? !_qq.HasCookie : !_api.CurrentUser.IsLoggedIn)
        {
            ShowToast("请先登录音乐账号");
            return;
        }
        _creationSource = _activeSource;
        NewPlaylistLabel.Text = _activeSource == MusicSource.QQ ? "新建 QQ 音乐歌单" : "新建网易云音乐歌单";
        CreatePlaylistEditor.Visibility = Visibility.Visible;
        NewPlaylistName.Clear();
        NewPlaylistName.Focus();
    }

    private void NewPlaylist_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter) { e.Handled = true; CreatePlaylist_Click(sender, e); }
        if (e.Key == Key.Escape) { e.Handled = true; CreatePlaylistEditor.Visibility = Visibility.Collapsed; }
    }

    private async void CreatePlaylist_Click(object sender, RoutedEventArgs e)
    {
        if (_creatingPlaylist || _activeSource != _creationSource) return;
        string name = NewPlaylistName.Text.Trim();
        if (name.Length == 0) { ShowToast("请输入歌单名称"); return; }
        if (_userPlaylists.Any(p => p.IsMine && p.Name == name)) { ShowToast("已有同名歌单"); return; }
        bool qq = _activeSource == MusicSource.QQ;
        long userId = _api.CurrentUser.UserId;
        string account = _qq.PlaylistAccount;
        bool SameUser() => _activeSource == _creationSource && (qq
            ? _qq.HasCookie && account == _qq.PlaylistAccount
            : _api.CurrentUser.IsLoggedIn && userId == _api.CurrentUser.UserId);
        _creatingPlaylist = true;
        NewPlaylistName.IsEnabled = CreatePlaylistSubmit.IsEnabled = false;
        try
        {
            long id = qq ? await _qq.CreatePlaylistAsync(name) : await _api.CreatePlaylistAsync(name);
            if (id <= 0) { ShowToast("平台未确认创建，请刷新歌单后核对"); return; }
            for (int i = 0; i < 4; ++i)
            {
                if (i > 0) await Task.Delay(i * 350);
                if (!SameUser()) return;
                var lists = qq ? await _qq.GetUserPlaylistsAsync() : await _api.GetUserPlaylistsAsync(userId);
                if (!SameUser()) return;
                var item = lists.FirstOrDefault(p => p.IsMine && (qq ? p.ExternalKind : p.Id) == id);
                if (item == null) continue;
                if (!_userPlaylists.Any(p => p.Id == item.Id)) _userPlaylists.Insert(FindLikedPlaylist() == null ? 0 : 1, item);
                SyncSidebarPlaylistGroups();
                SaveStartupCache();
                if (!_createdGroupOpen) ToggleCreatedHeader_Click(this, new RoutedEventArgs());
                ShowToast($"已创建歌单「{item.Name}」");
                return;
            }
            ShowToast("平台已受理，请稍后刷新歌单核对");
        }
        catch { ShowToast("无法确认创建结果，请刷新歌单后核对"); }
        finally
        {
            _creatingPlaylist = false;
            CreatePlaylistEditor.Visibility = Visibility.Collapsed;
            NewPlaylistName.IsEnabled = CreatePlaylistSubmit.IsEnabled = true;
        }
    }
}
