using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace CloudLitePlayer.Helpers;

// Keep the native pixel viewport for virtualization, but move the cached rows
// together between layout passes, inside the stationary viewport clip.
public sealed class TrackScrollPanel : VirtualizingStackPanel
{
    private readonly TranslateTransform _rows = new();
    private readonly TranslateTransform _thumb = new();
    private Track? _scrollTrack;
    private double? _displayedOffset;
    private double _arrangedOffset;
    internal WheelInputCadence WheelCadence { get; } = new();

    internal double DisplayedOffset => _arrangedOffset - _rows.Y;
    internal void Stop() => Display(DisplayedOffset, settle: true);

    protected override void OnVisualChildrenChanged(DependencyObject added, DependencyObject removed)
    {
        base.OnVisualChildrenChanged(added, removed);
        if (added is ListBoxItem row)
            row.RenderTransform = _rows;
    }

    internal void Display(double offset, bool settle)
    {
        if (_scrollTrack?.IsLoaded != true && ScrollOwner is { } owner &&
            owner.Template?.FindName("PART_VerticalScrollBar", owner) is ScrollBar bar &&
            bar.Template?.FindName("PART_Track", bar) is Track { Thumb: { } thumb } track)
        {
            _scrollTrack = track;
            thumb.RenderTransform = _thumb;
        }
        _displayedOffset = settle ? null : offset;
        double translation = _arrangedOffset - offset;
        // Rebase before the motion can outrun the prefetched rows. Apply the
        // new translation and the new row layout together in ArrangeOverride.
        if (settle || Math.Abs(translation) >= ViewportHeight / 4)
        {
            SetVerticalOffset(offset);
            InvalidateArrange();
        }
        else
            TranslateRows(translation);
    }

    protected override Size ArrangeOverride(Size size)
    {
        var arranged = base.ArrangeOverride(size);
        _arrangedOffset = VerticalOffset;
        TranslateRows(_displayedOffset is double offset ? _arrangedOffset - offset : 0);
        return arranged;
    }

    private void TranslateRows(double translation)
    {
        _rows.Y = translation;
        if (_scrollTrack is { Thumb: { } thumb } track && track.Maximum > track.Minimum)
        {
            double travel = track.ActualHeight - thumb.ActualHeight;
            _thumb.Y = -translation * travel / (track.Maximum - track.Minimum);
        }
        else
            _thumb.Y = 0;
    }
}
