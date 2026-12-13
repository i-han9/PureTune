namespace CloudLitePlayer.Helpers;

// Each input contributes a finite impulse; overlapping inputs add without
// restarting older impulses or competing to set the viewer's offset.
internal sealed class WheelScrollMotion(bool horizontal, double initialOffset, TrackScrollPanel? trackPanel, WheelInputCadence? cadence, double pixelScale = 0)
{
    internal const double DistancePerDetent = 110.4;
    private readonly List<(double Start, double Distance, double Duration)> _steps = [];
    private double _target = initialOffset;
    private double _unroundedTarget = initialOffset;

    internal bool Horizontal { get; } = horizontal;
    internal TrackScrollPanel? TrackPanel { get; } = trackPanel;
    internal bool Finished => _steps.Count == 0;

    internal void Add(double delta, double offset, double limit, double now)
    {
        if (_steps.Count > 0 && Math.Sign(delta) != Math.Sign(_steps[^1].Distance))
        {
            // Reverse from the displayed position without waiting for the old tail.
            _steps.Clear();
            _unroundedTarget = _target = offset;
        }
        // WPF rounds the arranged offset at rest. Match that endpoint during
        // interpolation, retaining fractional wheel input for subsequent steps.
        _unroundedTarget = Math.Clamp(_unroundedTarget + delta, 0, limit);
        double next = pixelScale > 0 && _unroundedTarget < limit
            ? Math.Min(limit, Math.Round(_unroundedTarget * pixelScale) / pixelScale)
            : _unroundedTarget;
        if (next != _target)
        {
            double duration = cadence?.Duration(now, delta) ?? (Horizontal ? 0.23 : 0.175);
            _steps.Add((now, next - _target, duration));
        }
        _target = next;
    }

    internal double OffsetAt(double now)
    {
        double remaining = 0;
        for (int i = _steps.Count - 1; i >= 0; i--)
        {
            var (start, distance, duration) = _steps[i];
            double progress = (now - start) / duration;
            if (progress >= 1)
                _steps.RemoveAt(i);
            else
            {
                // Velocity starts at zero, peaks at 1/4 duration, then coasts to rest.
                double tail = 1 - progress;
                double squared = tail * tail;
                remaining += distance * squared * squared * (1 + 4 * progress);
            }
        }
        return _target - remaining;
    }
}

internal sealed class WheelInputCadence
{
    private double _lastInput = double.NegativeInfinity;

    internal double Duration(double now, double distance)
    {
        // Spread isolated notches over more refreshes. Closely spaced packets
        // and small deltas from precision wheels retain the faster response.
        double isolated = Math.Clamp((now - _lastInput - 0.10) / 0.20, 0, 1);
        _lastInput = now;
        double detents = Math.Min(1, Math.Abs(distance) / WheelScrollMotion.DistancePerDetent);
        return 0.175 + 0.10 * isolated * detents;
    }
}
