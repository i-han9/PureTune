using System.IO;
using System.Windows;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private readonly DevicePlaylistStore _deviceLists = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "CloudLitePlayer", "playlists-local"));
    private bool _playlistEditing;
    private MusicSource _createOn;
    private string? _createAccount;
    private sealed record Destination(string Name, string Description, string CoverUrl, string Key,
        PlaylistItem? List = null, string? Account = null);
    private sealed record Choice(TrackItem Song, Destination? From, List<Destination> Targets);
    private Choice? _choice;

    private static string Platform(MusicSource source) => source == MusicSource.QQ ? "QQ 音乐" : "网易云音乐";
    private string? PlaylistOwner(MusicSource source) => source switch
    {
        MusicSource.Netease when _api.CurrentUser.IsLoggedIn => _api.CurrentUser.UserId.ToString(),
        MusicSource.QQ when _qq.HasCookie && _qq.AccountCacheKey != "anon" => _qq.AccountCacheKey,
        _ => null
    };

    private Task<List<PlaylistItem>> OwnedAsync(MusicSource source) => source == MusicSource.QQ
        ? _qq.GetUserPlaylistsAsync()
        : _api.GetUserPlaylistsAsync(_api.CurrentUser.UserId);

    private void DisplayPlaylist(PlaylistItem list, List<TrackItem> native, bool animate, long likedId)
    {
        List<TrackItem> extras = [];
        if (likedId == 0 && PlaylistSongEditor.CanEdit(list) && PlaylistOwner(list.Source) is string owner)
        {
            try { extras = _deviceLists.Read(DevicePlaylistStore.Overlay(list, owner)).Tracks; }
            catch { ShowToast("本机附加歌曲读取失败，已保留原文件"); }
        }

        // Never write local appendices to the provider's cache or track count.
        for (int i = 0; i < extras.Count; i++) extras[i].Index = native.Count + i + 1;
        ViewSubtitleText.Text = extras.Count == 0 ? $"共 {native.Count} 首歌曲" :
            $"平台 {native.Count} 首 · 本机附加 {extras.Count} 首";
        ReplaceCurrentTracks(extras.Count == 0 ? native : [.. native, .. extras], animate, likedId);
    }

    private void ManagePlaylists_Click(object sender, RoutedEventArgs e)
    {
        if (_playlistEditing) return;
        _createOn = _activeSource;
        _createAccount = PlaylistOwner(_createOn);
        CreateCloudButton.Content = _createOn == MusicSource.QQ ? "建在 QQ 音乐" : "建在网易云（私密）";
        CreateCloudButton.IsEnabled = _createAccount != null;
        NewPlaylistName.Clear();
        try { DeviceLists.ItemsSource = _deviceLists.Lists().Select(DeviceTarget).OrderBy(x => x.Name).ToArray(); }
        catch { ShowToast("本机歌单读取失败"); return; }
        ManagePlaylistsPopup.IsOpen = true;
    }

    private void CreateDeviceList_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var item = _deviceLists.Create(NewPlaylistName.Text);
            ManagePlaylistsPopup.IsOpen = false;
            OpenDeviceList(item.Key);
        }
        catch (InvalidOperationException ex) { ShowToast(ex.Message); }
        catch { ShowToast("本机歌单保存失败"); }
    }

    private async void CreateCloudList_Click(object sender, RoutedEventArgs e)
    {
        string name = NewPlaylistName.Text.Trim();
        var source = _createOn;
        var owner = _createAccount;
        if (name.Length == 0) { ShowToast("请输入歌单名称"); return; }
        if (_playlistEditing || owner == null || owner != PlaylistOwner(source) || _activeSource != source) return;
        _playlistEditing = true;
        ManagePlaylistsPopup.IsOpen = false;
        try
        {
            long id = source == MusicSource.QQ ? await _qq.CreatePlaylistAsync(name) : await _api.CreatePlaylistAsync(name);
            if (id <= 0 || owner != PlaylistOwner(source)) throw new InvalidOperationException();
            var lists = await OwnedAsync(source);
            var created = lists.FirstOrDefault(x => PlaylistSongEditor.CanEdit(x) && x.Source == source &&
                (source == MusicSource.QQ ? x.ExternalKind == id : x.Id == id));
            if (created == null || owner != PlaylistOwner(source)) throw new InvalidOperationException();
            if (_activeSource == source)
            {
                _userPlaylists.Clear();
                foreach (var list in lists) _userPlaylists.Add(list);
                SyncSidebarPlaylistGroups();
                SaveStartupCache();
            }
            ShowToast($"已在{Platform(source)}创建「{created.Name}」");
        }
        catch { ShowToast("暂未确认创建结果，请先刷新歌单再重试"); }
        finally { _playlistEditing = false; }
    }

    private void OpenDeviceList_Click(object sender, RoutedEventArgs e)
    {
        ManagePlaylistsPopup.IsOpen = false;
        if (sender is FrameworkElement { Tag: string key }) OpenDeviceList(key);
    }

    private void OpenDeviceList(string key, bool navigate = true)
    {
        DevicePlaylistStore.Entry list;
        try { list = _deviceLists.Read(key); }
        catch { ShowToast("无法打开本机歌单，文件可能已移除或损坏"); return; }
        if (navigate) PushNavAction(() => { OpenDeviceList(key); return Task.CompletedTask; });
        SetSidebarDrawerOpen(false);
        _activeViewKey = key;
        ++_playlistOpenGen;
        _currentSourcePlaylistId = 0;
        UserPlaylistsList.SelectedItem = FavPlaylistsList.SelectedItem = null;
        UpdateNavIndicators();
        for (int i = 0; i < list.Tracks.Count; i++) list.Tracks[i].Index = i + 1;
        ShowTrackView(list.Name, $"共 {list.Tracks.Count} 首歌曲", list.Tracks.FirstOrDefault()?.CoverUrl);
        ViewCategoryBadgeText.Text = "本机歌单";
        ReplaceCurrentTracks(list.Tracks, animateReveal: navigate);
    }

    private async void DeleteDeviceList_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string key }) return;
        ManagePlaylistsPopup.IsOpen = false;
        try
        {
            var item = _deviceLists.Read(key);
            if (!ConfirmPlaylistEdit($"删除本机歌单「{item.Name}」？音频文件和平台歌单都会保留。")) return;
            _deviceLists.Delete(key);
            if (_activeViewKey == key) await LoadDiscoverAsync();
        }
        catch { ShowToast("删除本机歌单失败"); }
    }

    private bool ConfirmPlaylistEdit(string message) => MessageBox.Show(this, message, "歌单管理",
        MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes;

    private static Destination DeviceTarget(DevicePlaylistStore.Entry item) =>
        new(item.Name, $"本机歌单 · {item.Tracks.Count} 首", item.Tracks.FirstOrDefault()?.CoverUrl ?? "", item.Key);

    private static Destination CloudTarget(PlaylistItem p, TrackItem song, string account)
    {
        bool native = p.Source == song.Source;
        return new(p.Name, Platform(p.Source) + (native ? " · 写入平台" : " · 仅本机附加"), p.CoverUrl,
            native ? "" : DevicePlaylistStore.Overlay(p, account), p, account);
    }

    private async void OpenAddToPlaylistPopup(FrameworkElement anchor, TrackItem song, bool fromView = false)
    {
        if (_playlistEditing) { ShowToast("正在核对上一次歌单操作"); return; }
        if (song.CloudSongId > 0 && !song.HasCloudCatalogMatch) { RejectUnsupportedFavorite(song); return; }
        List<Destination> targets;
        try { targets = _deviceLists.Lists().OrderBy(x => x.Name).Select(DeviceTarget).ToList(); }
        catch { ShowToast("本机歌单读取失败"); return; }

        Destination? from = null;
        if (fromView && _allTracksInView.Contains(song))
        {
            from = targets.Find(x => x.Key == _activeViewKey);
            var current = _createdPlaylists.FirstOrDefault(p => GetPlaylistCacheKey(p) == _activeViewKey);
            if (current != null && PlaylistSongEditor.CanEdit(current) && PlaylistOwner(current.Source) is string account)
                from = CloudTarget(current, song, account);
        }

        var choice = _choice = new(song, from, targets);
        AddToPlaylistSongText.Text = $"{song.Name} - {song.Artists}";
        RemoveFromPlaylistButton.Visibility = from == null ? Visibility.Collapsed : Visibility.Visible;
        MoveToPlaylist.IsChecked = false;
        MoveToPlaylist.Visibility = from?.Key == "" ? Visibility.Visible : Visibility.Collapsed;
        AddToPlaylistPopup.PlacementTarget = anchor;

        void AddTargets(IEnumerable<PlaylistItem> lists, MusicSource source, string owner)
        {
            foreach (var list in lists.Where(p => p.Source == source && PlaylistSongEditor.CanEdit(p)))
            {
                if (song.Source == source && !PlaylistSongEditor.CanWrite(song)) continue;
                targets.Add(CloudTarget(list, song, owner));
            }
        }

        if (song.Source != MusicSource.Local && PlaylistOwner(_activeSource) is string active)
            AddTargets(_createdPlaylists, _activeSource, active);
        ShowTargets();
        AddToPlaylistPopup.IsOpen = true;
        var other = _activeSource == MusicSource.QQ ? MusicSource.Netease : MusicSource.QQ;
        if (song.Source == MusicSource.Local || PlaylistOwner(other) is not string otherAccount) return;
        try
        {
            var lists = await OwnedAsync(other);
            if (!ReferenceEquals(_choice, choice) || !AddToPlaylistPopup.IsOpen || PlaylistOwner(other) != otherAccount) return;
            AddTargets(lists, other, otherAccount);
            ShowTargets();
        }
        catch { /* An unavailable second library must not block the local choices. */ }
    }

    private void MoveToPlaylist_Click(object sender, RoutedEventArgs e) => ShowTargets();

    private void ShowTargets()
    {
        if (_choice is not { } choice) return;
        bool moving = MoveToPlaylist.IsChecked == true;
        var lists = choice.Targets.Where(t =>
            (!moving || t.Key == "") &&
            (choice.From == null || (t.List != null ? t.List.Id != choice.From.List?.Id : t.Key != choice.From.Key))).ToList();
        AddToPlaylistList.ItemsSource = lists;
        AddToPlaylistEmptyText.Visibility = lists.Count > 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    private void AddToPlaylistTarget_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: Destination target } && _choice is { } choice)
            EditPlaylist(choice, MoveToPlaylist.IsChecked == true ? choice.From : null, target);
    }

    private void RemoveFromPlaylist_Click(object sender, RoutedEventArgs e)
    {
        if (_choice is { From: not null } choice) EditPlaylist(choice, choice.From, null);
    }

    private async void EditPlaylist(Choice choice, Destination? from, Destination? to)
    {
        if (_playlistEditing || (to != null && !choice.Targets.Contains(to))) return;
        var target = (to ?? from)!;
        var song = choice.Song;
        _choice = null;
        AddToPlaylistPopup.IsOpen = false;
        _playlistEditing = true;
        try
        {
            if (from != null)
            {
                string location = from.Key.Length == 0 ? Platform(song.Source) : "本机";
                string question = to == null
                    ? $"从{location}歌单「{from.Name}」移除《{song.Name}》？"
                    : $"将《{song.Name}》从{location}歌单「{from.Name}」移动到「{to.Name}」？";
                if (!ConfirmPlaylistEdit(question)) return;
            }
            if (target.List is { } cloud && target.Account != PlaylistOwner(cloud.Source))
            {
                ShowToast("账号已变化，请重新选择歌单");
                return;
            }
            if (target.Key.Length != 0)
            {
                if (to != null && from != null) return;
                if (!_deviceLists.Change(target.Key, song, to != null))
                {
                    ShowToast(to == null ? "本机歌单中已无这首歌" : "本机已添加这首歌");
                    return;
                }
                if (_activeViewKey == target.Key) OpenDeviceList(target.Key, navigate: false);
                if (target.List is { } list && _activeViewKey == GetPlaylistCacheKey(list))
                    DisplayPlaylist(list, _allTracksInView.Where(t => t.Source == list.Source).ToList(), false, 0);
                ShowToast(to == null ? "已从本机移除" : $"已在本机添加到「{target.Name}」");
                return;
            }

            bool SameAccount() => target.Account != null && PlaylistOwner(song.Source) == target.Account &&
                (from == null || from.Account == target.Account);
            var editor = new PlaylistSongEditor(SameAccount, () => OwnedAsync(song.Source),
                p => p.Source == MusicSource.QQ
                    ? _qq.GetPlaylistSongsAsync(p.ExternalId, p.ExternalKind, requireComplete: true)
                    : _api.GetPlaylistTracksAsync(p.Id, requireComplete: true),
                async (p, t, add) => p.Source == MusicSource.QQ
                    ? await _qq.ChangePlaylistSongAsync(p, t, add)
                    : (await _api.ChangePlaylistSongAsync(p.Id, t.Id, add)).Ok,
                RefreshEditedPlaylist);
            ShowToast(await editor.EditAsync(song, from?.List, to?.List));
        }
        catch { ShowToast("歌单更新未确认，请刷新后再试"); }
        finally { _playlistEditing = false; }
    }

    private void RefreshEditedPlaylist(PlaylistItem list, List<TrackItem> tracks)
    {
        var key = GetPlaylistCacheKey(list);
        var sidebar = _createdPlaylists.FirstOrDefault(p => GetPlaylistCacheKey(p) == key);
        if (sidebar != null) sidebar.TrackCount = tracks.Count;
        CachePlaylistInMemory(key, tracks);
        _ = Task.Run(() => LocalCacheService.SavePlaylistTracks(key, tracks));
        if (_activeViewKey != key) return;
        ++_playlistOpenGen;
        DisplayPlaylist(list, tracks, false, 0);
    }
}
