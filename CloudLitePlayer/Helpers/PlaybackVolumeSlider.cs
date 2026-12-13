using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace CloudLitePlayer.Helpers;

public sealed class PlaybackVolumeSlider : Slider
{
    private TransportFill? _fill;

    public override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        _fill = GetTemplateChild("VolumeFill") as TransportFill;
        UpdateFill(false);
    }

    protected override void OnValueChanged(double oldValue, double newValue)
    {
        base.OnValueChanged(oldValue, newValue);
        UpdateFill(true);
    }

    private void UpdateFill(bool animate) =>
        _fill?.SetRatio(Maximum > Minimum ? (Value - Minimum) / (Maximum - Minimum) : 0, animate);

    private void SetFromMouse(MouseEventArgs e)
    {
        FrameworkElement rail = (FrameworkElement?)_fill ?? this;
        double ratio = TransportFill.PointerRatio(rail, e.GetPosition(rail).X);
        SetCurrentValue(ValueProperty, Minimum + ratio * (Maximum - Minimum));
    }

    protected override void OnPreviewMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        Focus();
        if (!CaptureMouse()) return;
        SetFromMouse(e);
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (IsMouseCaptured && e.LeftButton == MouseButtonState.Pressed) SetFromMouse(e);
    }

    protected override void OnIsMouseCapturedChanged(DependencyPropertyChangedEventArgs e)
    {
        base.OnIsMouseCapturedChanged(e);
        if (GetTemplateChild("RailScale") is ScaleTransform scale)
            TransportFill.SetHeld(scale, IsMouseCaptured);
    }

    protected override void OnPreviewMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        if (!IsMouseCaptured) return;
        SetFromMouse(e);
        ReleaseMouseCapture();
        e.Handled = true;
    }
}
