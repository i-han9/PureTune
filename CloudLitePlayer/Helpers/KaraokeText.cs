using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using CloudLitePlayer.Models;

namespace CloudLitePlayer.Helpers;

/// <summary>Only the singing line animates. The next one can be shaped while idle.</summary>
public sealed class KaraokeText : Control
{
    public static readonly DependencyProperty LineHeightProperty = DependencyProperty.Register(
        nameof(LineHeight), typeof(double), typeof(KaraokeText),
        new FrameworkPropertyMetadata(41d, FrameworkPropertyMetadataOptions.AffectsMeasure));

    public static readonly DependencyProperty SingingProperty = DependencyProperty.Register(
        nameof(Singing), typeof(bool), typeof(KaraokeText),
        new FrameworkPropertyMetadata(false, FrameworkPropertyMetadataOptions.AffectsRender));

    public double LineHeight
    {
        get => (double)GetValue(LineHeightProperty);
        set => SetValue(LineHeightProperty, value);
    }

    public bool Singing
    {
        get => (bool)GetValue(SingingProperty);
        set => SetValue(SingingProperty, value);
    }

    public LyricWordClock Clock { get; set; } = null!;

    private FormattedText? _layout;
    private readonly List<Slice> _slices = [];

    public KaraokeText()
    {
        Focusable = false;
        DataContextChanged += (_, _) => { InvalidateMeasure(); InvalidateVisual(); };
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible && Singing && _slices.Count > 0) Clock.Attach(this);
            else Clock?.Detach(this);
        };
    }

    private FormattedText Format(string text, double width) =>
        new(text, CultureInfo.CurrentUICulture, FlowDirection,
            new Typeface(FontFamily, FontStyle, FontWeight, FontStretch),
            FontSize, Foreground, VisualTreeHelper.GetDpi(this).PixelsPerDip)
        {
            LineHeight = LineHeight,
            Trimming = TextTrimming.None,
            MaxTextWidth = Math.Clamp(width, 1, 100000)
        };

    protected override Size MeasureOverride(Size constraint)
    {
        _layout = Format((DataContext as LyricLine)?.Text ?? "", constraint.Width);
        return new Size(_layout.Width, _layout.Height);
    }

    protected override void OnRender(DrawingContext dc)
    {
        _slices.Clear();
        if (_layout == null || !Singing || DataContext is not LyricLine { Words.Count: > 0 } line)
        {
            Clock.Detach(this);
            if (_layout != null) dc.DrawText(_layout, new Point());
            return;
        }

        var ready = Clock.Next;
        if (ready?.Layout != _layout) ready = Shape(_layout, line);
        else Clock.Next = null;
        foreach (var item in ready.StaticParts) dc.DrawDrawing(item);
        foreach (var (run, slice) in ready.Parts)
        {
            _slices.Add(slice);
            dc.PushTransform(slice.Motion);
            dc.DrawGlyphRun(slice.Ink, run);
            dc.Pop();
        }
        if (IsVisible) Clock.Attach(this);
    }

    internal sealed class Prepared(FormattedText layout)
    {
        internal FormattedText Layout { get; } = layout;
        internal List<Drawing> StaticParts { get; } = [];
        internal List<(GlyphRun Run, Slice Part)> Parts { get; } = [];
    }

    internal void Prepare()
    {
        if (_layout != null && Clock.Next?.Layout != _layout && !Singing && DataContext is LyricLine { Words.Count: > 0 } line)
            Clock.Next = Shape(_layout, line);
    }

    private Prepared Shape(FormattedText layout, LyricLine line)
    {
        var ready = new Prepared(layout);
        // Let WPF shape and wrap the entire paragraph first. Per-word brushes
        // mark the runs without manually measuring letters or breaking CJK fallback.
        var formatted = Format(line.Text, layout.MaxTextWidth);
        var marks = new Dictionary<Brush, LyricWord>();
        foreach (var word in line.Words)
        {
            var mark = new SolidColorBrush(Colors.White);
            marks.Add(mark, word);
            formatted.SetForegroundBrush(mark, word.Offset, word.Length);
        }
        var paragraph = new DrawingGroup();
        using (var sink = paragraph.Open()) sink.DrawText(formatted, new Point());

        // A word can span multiple glyph runs (font fallback, wrap, mixed scripts).
        // Sweep those fragments in order across their combined advance width.
        var runs = new List<(GlyphRun Run, LyricWord Word, double Width, double Offset)>();
        var widths = new Dictionary<LyricWord, double>();
        Collect(paragraph);
        foreach (var (run, word, width, offset) in runs)
        {
            var slice = new Slice(run, word, width, offset, widths[word], FontSize);
            ready.Parts.Add((run, slice));
        }
        return ready;

        void Collect(Drawing drawing)
        {
            if (drawing is DrawingGroup group)
            {
                foreach (var child in group.Children) Collect(child);
            }
            else if (drawing is GlyphRunDrawing glyph && marks.TryGetValue(glyph.ForegroundBrush, out var word))
            {
                double width = glyph.GlyphRun.AdvanceWidths.Sum();
                double offset = widths.GetValueOrDefault(word);
                runs.Add((glyph.GlyphRun, word, width, offset));
                widths[word] = offset + width;
            }
            else ready.StaticParts.Add(drawing);
        }
    }

    internal void ShowPosition(double milliseconds)
    {
        foreach (var slice in _slices) slice.Update(milliseconds);
    }

    internal sealed class Slice(GlyphRun run, LyricWord word, double width, double offset, double total, double em)
    {
        internal readonly MatrixTransform Motion = new();
        internal readonly LinearGradientBrush Ink = new(Colors.White, Color.FromArgb(119, 255, 255, 255), 0)
        {
            MappingMode = BrushMappingMode.Absolute
        };
        private readonly double _duration = Math.Max(1, word.DurationMs);
        // Motion trails the first ink, but the crest belongs to the word's
        // actual end, even for a brief syllable or a long held note.
        private readonly double _delay = Math.Min(Math.Max(1, word.DurationMs) * 0.14, 55);
        private readonly double _tail = Math.Clamp(480 + word.DurationMs * 0.32, 540, 880);
        private readonly double _height = Math.Min(em * 0.038, 1.8);
        private double _lastInk = double.NaN;
        private double _lastMotion = double.NaN;

        internal void Update(double milliseconds)
        {
            double elapsed = milliseconds - word.StartMs;
            // Ink always follows the original QRC interval, including very short syllables.
            double inkTime = Math.Clamp(elapsed, 0, _duration);
            if (inkTime != _lastInk)
            {
                _lastInk = inkTime;
                double feather = Math.Min(em * 0.32, total * 0.45);
                double edge = run.BaselineOrigin.X - offset + inkTime / _duration * (total + feather);
                Ink.StartPoint = new Point(edge - feather, 0);
                Ink.EndPoint = new Point(edge, 0);
            }

            double t = Math.Clamp(elapsed, 0, _duration + _tail);
            if (t == _lastMotion) return;
            _lastMotion = t;

            // Both sides have zero velocity at the crest. Neighbouring words
            // overlap during release; a sung word stays slightly raised.
            double rise = Smooth(Math.Max(0, (inkTime - _delay) / (_duration - _delay)));
            double settle = Smooth(Math.Max(0, t - _duration) / _tail);
            double lift = rise * (1 - settle);
            double scale = 1 + 0.006 * lift;
            var matrix = Matrix.Identity;
            matrix.ScaleAt(scale, scale, run.BaselineOrigin.X + width / 2, run.BaselineOrigin.Y - em * 0.4);
            matrix.Translate(0, -_height * (0.44 * rise + 0.56 * lift));
            Motion.Matrix = matrix;
        }

        private static double Smooth(double x) => x * x * (3 - 2 * x);
    }
}
