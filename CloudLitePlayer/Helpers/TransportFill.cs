using System.Diagnostics;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace CloudLitePlayer.Helpers;

// The input value is authoritative. Only the painted edge follows it between input events.
public sealed class TransportFill : FrameworkElement
{
    public static readonly DependencyProperty FillProperty = DependencyProperty.Register(nameof(Fill),
        typeof(Brush), typeof(TransportFill), new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));
    public Brush? Fill { get => (Brush?)GetValue(FillProperty); set => SetValue(FillProperty, value); }

    private readonly RectangleGeometry _shape = new();
    private double _target;
    private double _shown;
    private long _lastFrame;

    public TransportFill()
    {
        IsHitTestVisible = false;
        IsVisibleChanged += (_, _) => { if (!IsVisible) Settle(); };
    }

    internal static double PointerRatio(FrameworkElement track, double x)
    {
        double width = track.ActualWidth;
        double pixel = 1 / VisualTreeHelper.GetDpi(track).DpiScaleX;
        if (width <= 0 || x <= pixel) return 0;
        return x >= width - pixel ? 1 : x / width;
    }

    internal static void SetHeld(ScaleTransform scale, bool held)
    {
        double target = held ? 1.42 : 1;
        double from = scale.ScaleY;
        scale.ScaleY = target;
        var animation = SystemParameters.ClientAreaAnimation
            ? new DoubleAnimation(from, target, TimeSpan.FromMilliseconds(held ? 100 : 170))
            {
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
                FillBehavior = FillBehavior.Stop
            } : null;
        scale.BeginAnimation(ScaleTransform.ScaleYProperty, animation);
    }

    internal void SetRatio(double ratio, bool animate = false)
    {
        _target = Math.Clamp(ratio, 0, 1);
        if (_lastFrame != 0) return; // The next frame consumes the newest target, including reversals.
        if (_shown == _target) return;
        if (animate && IsVisible && ActualWidth > 0 && SystemParameters.ClientAreaAnimation)
        {
            _lastFrame = Stopwatch.GetTimestamp();
            CompositionTarget.Rendering += FollowTarget;
        }
        else Settle();
    }

    private void FollowTarget(object? sender, EventArgs e)
    {
        long now = Stopwatch.GetTimestamp();
        double dt = Stopwatch.GetElapsedTime(_lastFrame, now).TotalSeconds;
        _lastFrame = now;
        _shown += (_target - _shown) * (1 - Math.Exp(-dt / 0.033));
        if (Math.Abs(_target - _shown) * ActualWidth < 0.10) Settle();
        else UpdateShape();
    }

    private void Settle()
    {
        if (_lastFrame != 0)
        {
            CompositionTarget.Rendering -= FollowTarget;
            _lastFrame = 0;
        }
        _shown = _target;
        UpdateShape();
    }

    private void UpdateShape()
    {
        _shape.Rect = new Rect(0, 0, ActualWidth * _shown, ActualHeight);
    }

    protected override void OnRenderSizeChanged(SizeChangedInfo info)
    {
        base.OnRenderSizeChanged(info);
        _shape.RadiusX = _shape.RadiusY = ActualHeight / 2;
        UpdateShape();
    }

    protected override void OnRender(DrawingContext dc) => dc.DrawGeometry(Fill, null, _shape);
}
