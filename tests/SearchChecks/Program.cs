using System.Collections.ObjectModel;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using CloudLitePlayer;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

internal static class Program
{
    [STAThread]
    private static int Main()
    {
        try { Run(); return 0; }
        catch (Exception ex) { Console.Error.WriteLine(ex); return 1; }
    }

    private static void Run()
    {
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext());
        var app = new App { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.InitializeComponent();
        // Only initialize production BAML. No network client, startup cache or visible player.
        var window = (MainWindow)RuntimeHelpers.GetUninitializedObject(typeof(MainWindow));
        typeof(Window).GetConstructor(Type.EmptyTypes)!.Invoke(window, BindingFlags.Default, null, [], null);
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        void Set(string key, object value) => typeof(MainWindow).GetField(key, flags)!.SetValue(window, value);
        T Get<T>(string key) => (T)typeof(MainWindow).GetField(key, flags)!.GetValue(window)!;
        T Ui<T>(string name) => (T)window.FindName(name);
        using var player = new AudioPlayerService();
        Set("_player", player);
        Set("_settings", new AppSettings { TargetFps = 60 });
        Set("_initializingSettings", true);
        Set("_syncingVolume", true);
        Set("_suppressFilterRebuild", true);
        Set("_userPlaylists", new ObservableCollection<PlaylistItem>());
        Set("_createdPlaylists", new ObservableCollection<PlaylistItem>());
        Set("_favPlaylists", new ObservableCollection<PlaylistItem>());
        Set("_collectedAlbums", new ObservableCollection<AlbumItem>());
        Set("_statsRankTracks", new List<TrackItem>());
        Set("_artistAlbums", new ObservableCollection<AlbumItem>());
        Set("_artistTopSongs9", new ObservableCollection<TrackItem>());
        Set("_activeSource", MusicSource.Netease);
        Set("_likedSongIds", new HashSet<long> { 7 });
        Set("_qqLikedExternalIds", new HashSet<string>());
        Set("_navHistory", new Stack<Func<Task>>());
        Set("_globalSmoothScrolls", new Dictionary<ScrollViewer, (double, double)>());
        Set("_searchOffsets", new Dictionary<MusicSource, double>());
        var cache = new Dictionary<MusicSource, (List<TrackItem>, List<ArtistSuggestion>)>();
        Set("_searchResults", cache);
        window.InitializeComponent();

        const string keyword = "测试";
        static List<TrackItem> Rows(MusicSource source) => Enumerable.Range(1, 40).Select(i =>
            new TrackItem { Source = source, Id = i, Name = $"{source} {i}", ExternalId = $"id{i}" }).ToList();
        var qq = Rows(MusicSource.QQ);
        var ne = Rows(MusicSource.Netease);
        cache[MusicSource.QQ] = (qq, []);
        cache[MusicSource.Netease] = (ne, [new ArtistSuggestion { Name = "歌手" }]);
        var list = Ui<ListBox>("TracksListBox");
        var artists = Ui<StackPanel>("SearchArtistsSection");
        void Switch(MusicSource source)
        {
            var method = typeof(MainWindow).GetMethod("ExecuteSearchKeywordAsync", flags)!;
            ((Task)method.Invoke(window, [keyword, source, true])!).GetAwaiter().GetResult();
        }
        void Arrange()
        {
            list.Measure(new Size(850, 320));
            list.Arrange(new Rect(0, 0, 850, 320));
            list.UpdateLayout();
            Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
            list.UpdateLayout();
        }

        Switch(MusicSource.Netease);
        Arrange();
        var scroll = Descendant<ScrollViewer>(list)!;
        scroll.ScrollToVerticalOffset(450);
        Arrange();
        double left = scroll.VerticalOffset;
        Check(left > 100 && ne[6].IsLiked && artists.Visibility == Visibility.Visible, "NetEase results");
        var pending = Get<CancellationTokenSource>("_searchCts").Token;
        Ui<RadioButton>("SearchQQTab").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Arrange();
        Check(pending.IsCancellationRequested && ReferenceEquals(list.ItemsSource, qq), "cancel previous request");
        Check(!qq[6].IsLiked && scroll.VerticalOffset == 0 && artists.Visibility == Visibility.Collapsed, "isolated QQ state");
        scroll.ScrollToVerticalOffset(850);
        Arrange();
        double right = scroll.VerticalOffset;
        Check(right > left, "QQ scroll");
        Switch(MusicSource.Netease);
        Arrange();
        Check(scroll.VerticalOffset == left, "restore NetEase position");
        Switch(MusicSource.QQ);
        Switch(MusicSource.Netease);
        Arrange();
        Check(scroll.VerticalOffset == left, "rapid return");
        Switch(MusicSource.QQ);
        Arrange();
        Check(scroll.VerticalOffset == right, "restore QQ position after rapid return");
        Check(Get<MusicSource>("_activeSource") == MusicSource.Netease &&
              Get<Stack<Func<Task>>>("_navHistory").Count == 0, "global source and back stack unchanged");
        typeof(MainWindow).GetMethod("ShowTrackView", flags)!.Invoke(window, ["测试歌单", "", null]);
        Check(Ui<Border>("SearchPlatforms").Visibility == Visibility.Collapsed &&
              Ui<Border>("ViewCategoryBadge").Visibility == Visibility.Visible, "no tabs on playlists");
        Console.WriteLine("PASS source tabs, likes, artists, cancellation, scroll restoration and back stack.");
    }

    private static T? Descendant<T>(DependencyObject root) where T : DependencyObject
    {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is T target) return target;
            if (Descendant<T>(child) is { } found) return found;
        }
        return null;
    }

    private static void Check(bool ok, string name)
    {
        if (!ok) throw new InvalidOperationException(name);
    }
}
