using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using CloudLitePlayer.Services;

namespace CloudLitePlayer.Helpers;

/// <summary>
/// Attached property that loads artwork through our fast pooled + disk-cached ImageCacheService
/// instead of WPF's slow WinINet URL loader, with automatic cancellation on virtualized item recycling
/// and frame-paced UI texture commits (max 3 covers/frame).
/// </summary>
public static class AsyncImage
{
    public static ImageCacheService? CacheService { get; set; }

    private static readonly DoubleAnimation SharedFadeInAnim = CreateFrozenFadeIn();

    // 按帧分批提交封面到 UI 树，避免 20~40 张图同一帧集中上传 GPU 纹理引发瞬时掉帧
    private const int MaxCommitsPerFrame = 3;
    private static readonly Queue<(FrameworkElement Img, string Url, int Size, BitmapImage Bmp)> PendingCommits = new();
    private static bool _drainScheduled;
    private static TimeSpan? _lastCommitFrame;

    private static DoubleAnimation CreateFrozenFadeIn()
    {
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        ease.Freeze();
        var anim = new DoubleAnimation(0.0, 1.0, TimeSpan.FromMilliseconds(160)) { EasingFunction = ease };
        anim.Freeze();
        return anim;
    }

    public static readonly DependencyProperty UrlProperty =
        DependencyProperty.RegisterAttached(
            "Url",
            typeof(string),
            typeof(AsyncImage),
            new PropertyMetadata(null, OnUrlChanged));

    public static readonly DependencyProperty DecodeSizeProperty =
        DependencyProperty.RegisterAttached(
            "DecodeSize",
            typeof(int),
            typeof(AsyncImage),
            new PropertyMetadata(80, OnDecodeSizeChanged));

    private static void OnDecodeSizeChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is FrameworkElement img && img is Image or Border && !string.IsNullOrWhiteSpace(GetUrl(img)))
        {
            LoadImageForElement(img, GetUrl(img));
        }
    }

    private static readonly DependencyProperty ActiveCtsProperty =
        DependencyProperty.RegisterAttached(
            "ActiveCts",
            typeof(CancellationTokenSource),
            typeof(AsyncImage),
            new PropertyMetadata(null));

    public static string? GetUrl(DependencyObject obj) => (string?)obj.GetValue(UrlProperty);
    public static void SetUrl(DependencyObject obj, string? value) => obj.SetValue(UrlProperty, value);

    public static int GetDecodeSize(DependencyObject obj) => (int)obj.GetValue(DecodeSizeProperty);
    public static void SetDecodeSize(DependencyObject obj, int value) => obj.SetValue(DecodeSizeProperty, value);

    private static void OnUrlChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not FrameworkElement img || img is not (Image or Border))
            return;
        LoadImageForElement(img, e.NewValue as string);
    }

    // Recycled rows have a fixed artwork slot. Repainting a brush does not
    // invalidate the row's measured size as changing Image.Source would.
    private static ImageSource? Current(FrameworkElement view) => view is Image image
        ? image.Source : ((view as Border)?.Background as ImageBrush)?.ImageSource;

    private static void Paint(FrameworkElement view, BitmapImage? bitmap)
    {
        if (view is Image image) { image.Source = bitmap; return; }
        if (view is not Border slot) return;
        if (bitmap == null) { slot.Background = null; return; }
        var brush = new ImageBrush(bitmap) { Stretch = Stretch.UniformToFill };
        brush.Freeze();
        slot.Background = brush;
    }

    private static bool InViewport(FrameworkElement view)
    {
        if (view is not Border) return true;
        for (DependencyObject? p = view; p != null; p = VisualTreeHelper.GetParent(p))
        {
            if (p is not ScrollViewer scroll) continue;
            var bounds = view.TransformToAncestor(scroll).TransformBounds(new Rect(view.RenderSize));
            return bounds.IntersectsWith(new Rect(scroll.RenderSize));
        }
        return true;
    }

    private static async void LoadImageForElement(FrameworkElement img, string? url)
    {
        if (CacheService == null)
            return;

        // Cancel any previous in-flight load for this recycled Image control
        if (img.GetValue(ActiveCtsProperty) is CancellationTokenSource oldCts)
        {
            oldCts.Cancel();
            oldCts.Dispose();
            img.SetValue(ActiveCtsProperty, null);
        }

        if (string.IsNullOrWhiteSpace(url))
        {
            Paint(img, null);
            return;
        }

        int size = GetDecodeSize(img);

        // 0ms synchronous RAM cache hit
        var cached = CacheService.TryGetCached(url, size);
        if (cached != null)
        {
            img.BeginAnimation(UIElement.OpacityProperty, null);
            img.Opacity = 1.0;
            Paint(img, cached);
            return;
        }

        // Clear stale recycled image immediately so wrong cover never flashes
        Paint(img, null);

        var cts = new CancellationTokenSource();
        img.SetValue(ActiveCtsProperty, cts);

        try
        {
            var bmp = await CacheService.GetImageAsync(url, size, cts.Token);
            if (!cts.IsCancellationRequested && bmp != null && GetUrl(img) == url && GetDecodeSize(img) == size)
            {
                EnqueueCommit(img, url, size, bmp);
            }
        }
        catch (OperationCanceledException) { }
        finally
        {
            if (ReferenceEquals(img.GetValue(ActiveCtsProperty), cts))
                img.SetValue(ActiveCtsProperty, null);
            cts.Dispose();
        }
    }

    private static void EnqueueCommit(FrameworkElement img, string url, int size, BitmapImage bmp)
    {
        PendingCommits.Enqueue((img, url, size, bmp));
        if (_drainScheduled)
            return;

        _drainScheduled = true;
        CompositionTarget.Rendering += DrainPendingCommits;
    }

    private static void DrainPendingCommits(object? sender, EventArgs e)
    {
        var frame = ((RenderingEventArgs)e).RenderingTime;
        if (_lastCommitFrame == frame) return;
        _lastCommitFrame = frame;
        int committed = 0;
        while (PendingCommits.Count > 0 && committed < MaxCommitsPerFrame)
        {
            var (img, url, size, bmp) = PendingCommits.Dequeue();

            // 已被虚拟化回收或已切换 URL/不可见的控件直接跳过，0ms 省去无效 GPU 纹理上传
            if (GetUrl(img) != url || GetDecodeSize(img) != size || ReferenceEquals(Current(img), bmp))
                continue;

            Paint(img, bmp);
            if (size > 80 && img.IsVisible && InViewport(img))
            {
                img.BeginAnimation(UIElement.OpacityProperty, SharedFadeInAnim);
            }
            else
            {
                img.BeginAnimation(UIElement.OpacityProperty, null);
                img.Opacity = 1.0;
            }
            committed++;
        }

        if (PendingCommits.Count > 0) return;
        CompositionTarget.Rendering -= DrainPendingCommits;

        _drainScheduled = false;
    }
}
