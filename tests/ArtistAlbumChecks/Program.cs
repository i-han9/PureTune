using System.Collections.ObjectModel;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using CloudLitePlayer;
using CloudLitePlayer.Helpers;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext());
        var app = new App { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.InitializeComponent();

        // Initialize the real BAML without constructing network, playback or cache services.
        var window = (MainWindow)RuntimeHelpers.GetUninitializedObject(typeof(MainWindow));
        typeof(Window).GetConstructor(Type.EmptyTypes)!.Invoke(window, BindingFlags.Default, null, [], null);
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        FieldInfo Field(string name) => typeof(MainWindow).GetField(name, flags)!;
        void Call(string name, params object[] args) => typeof(MainWindow).GetMethod(name, flags)!.Invoke(window, args);
        var shown = new ObservableCollection<AlbumItem>();
        Field("_artistAlbums").SetValue(window, shown);
        Field("_settings").SetValue(window, new AppSettings());
        Field("_initializingSettings").SetValue(window, true);
        Field("_syncingVolume").SetValue(window, true);
        Field("_suppressFilterRebuild").SetValue(window, true);
        window.InitializeComponent();
        var profile = (ScrollViewer)window.FindName("ArtistProfileView");
        var more = (Button)window.FindName("ArtistShowMoreAlbumsBtn");
        var albumGrid = (ItemsControl)window.FindName("ArtistAlbumsGrid");
        var rankingGrid = (ItemsControl)window.FindName("ArtistTopSongsGrid");
        var first = Enumerable.Range(1, 100).Select(i => new AlbumItem { Name = $"A{i}" }).ToList();
        var second = Enumerable.Range(1, 49).Select(i => new AlbumItem { Name = $"B{i}" }).ToList();
        var card = CheckLayout(rankingGrid, albumGrid, first);
        static MouseButtonEventArgs Left(RoutedEvent kind) => new(Mouse.PrimaryDevice, 0, MouseButton.Left) { RoutedEvent = kind };
        void Press() => card.RaiseEvent(Left(UIElement.PreviewMouseLeftButtonDownEvent));
        void Release() => card.RaiseEvent(Left(UIElement.MouseLeftButtonUpEvent));
        bool Pressed() => Field("_albumPress").GetValue(window) != null;
        Release();
        Press();
        Check(Pressed(), "card press");
        card.RaiseEvent(new RoutedEventArgs(FrameworkElement.UnloadedEvent));
        Check(!Pressed(), "unloaded card cancelled");
        Press();
        card.Tag = second[0];
        Release();
        Check(!Pressed() && !profile.IsVisible, "rebound card cancelled");

        profile.Visibility = Visibility.Visible;
        void Expand() => more.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Call("PopulateArtistAlbumsPaged", first);
        Check(shown.Count == 24 && more.Visibility == Visibility.Visible, "initial page");
        Expand();
        Check(shown.Count is > 24 and < 100, "first batch");
        Call("ResetArtistAlbums");
        Pump(100);
        Check(shown.Count == 0 && more.Visibility == Visibility.Collapsed, "stale artist while loading");
        Call("PopulateArtistAlbumsPaged", first);
        Expand();
        Call("PopulateArtistAlbumsPaged", second);
        Pump(100);
        Check(shown.SequenceEqual(second.Take(24)), "old artist cannot append after switching");
        Expand();
        Expand();
        for (int i = 0; i < 50 && shown.Count < second.Count; i++) Pump(20);
        Check(shown.SequenceEqual(second), "duplicate expand ignored and order preserved");
        Call("PopulateArtistAlbumsPaged", first);
        Expand();
        int partial = shown.Count;
        profile.Visibility = Visibility.Collapsed;
        Pump(100);
        Check(shown.Count == partial, "stop if hidden");
        Console.WriteLine("PASS artist grid at 100–200% DPI, navigation, repeated expansion, cancellation and card presses.");
    }

    private static void Check(bool ok, string label)
    {
        if (!ok) throw new InvalidOperationException(label);
    }

    private static void Pump(int ms)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(ms) };
        timer.Tick += (_, _) => { timer.Stop(); frame.Continue = false; };
        timer.Start();
        Dispatcher.PushFrame(frame);
    }

    private static StackPanel CheckLayout(ItemsControl rankingGrid, ItemsControl albumGrid, List<AlbumItem> data)
    {
        static FrameworkElement Card(ItemsControl list, int i) =>
            (FrameworkElement)VisualTreeHelper.GetChild(list.ItemContainerGenerator.ContainerFromIndex(i), 0);
        StackPanel? result = null;
        data[0].Name = new string('长', 80);
        foreach (double dpi in new[] { 1.0, 1.25, 1.5, 1.75, 2.0 })
        {
            var root = new StackPanel { UseLayoutRounding = true, SnapsToDevicePixels = true };
            VisualTreeHelper.SetRootDpi(root, new DpiScale(dpi, dpi));
            var ranking = new ItemsControl
            {
                Margin = new Thickness(326, 0, 0, 0),
                ItemsPanel = rankingGrid.ItemsPanel, ItemTemplate = rankingGrid.ItemTemplate,
                ItemsSource = Enumerable.Range(1, 9).Select(i => new TrackItem { Name = $"曲目 {i}" }).ToArray()
            };
            var albums = new ItemsControl
            {
                Margin = albumGrid.Margin, ItemsPanel = albumGrid.ItemsPanel, ItemTemplate = albumGrid.ItemTemplate,
                ItemsSource = data.Take(24).ToArray()
            };
            root.Children.Add(ranking);
            root.Children.Add(albums);
            foreach (var (width, columns) in new[] { (825, 5), (593, 4), (1166, 7), (1320, 8), (825, 5) })
            {
                root.Measure(new Size(width, double.PositiveInfinity));
                root.Arrange(new Rect(0, 0, width, root.DesiredSize.Height));
                root.UpdateLayout();
                var last = Card(ranking, 2);
                double edge = last.TranslatePoint(new Point(last.ActualWidth, 0), root).X;
                result = (StackPanel)Card(albums, 0);
                double previous = 0;
                for (int i = 0; i < albums.Items.Count; i++)
                {
                    var cover = (ArtistAlbumCover)((StackPanel)Card(albums, i)).Children[0];
                    var top = cover.TranslatePoint(default, root);
                    string at = $"dpi {dpi}, width {width}, album {i}";
                    Check(cover.ActualWidth > 0 && cover.ActualWidth == cover.ActualHeight &&
                          cover.Clip is RectangleGeometry clip && clip.Rect.Size == cover.RenderSize, "square " + at);
                    if (i % columns == 0) Check(Math.Abs(top.X) * dpi < 0.01, "left edge " + at);
                    else Check(Math.Abs(top.X - previous - 16) * dpi < 1.01, "gap " + at);
                    previous = top.X + cover.ActualWidth;
                    if ((i + 1) % columns == 0)
                        Check(Math.Abs(previous - edge) * dpi < 1.01, "right edge " + at);
                }
            }
        }
        return result!;
    }
}
