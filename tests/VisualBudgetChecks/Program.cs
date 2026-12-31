using System.IO;
using System.Text.Json;
using CloudLitePlayer.Services;

// rates.json: monitor Hz -> Auto, Energy saving, Balanced, Smooth, Extreme.
// Each pair is [rhythm, flow]. Neither expected rate is read from production code.
var cases = JsonSerializer.Deserialize<Dictionary<int, int[][]>>(
    File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "rates.json")))!;
int checks = 0;
var failures = new List<string>();
void Check(bool ok, string message)
{
    checks++;
    if (!ok) failures.Add(message);
}

foreach (var (hz, profiles) in cases)
{
    Check(profiles.Length == 5, $"missing profile at {hz}");
    for (int mode = 0; mode < 5; mode++)
    {
        var expected = new VisualBudget(profiles[mode][0], profiles[mode][1]);
        var actual = VisualBudget.For(mode, hz);
        Check(expected == actual, $"{hz} Hz profile {mode}: expected {expected}, got {actual}");
    }
}
Check(cases.Count == 36, "incomplete rate matrix");
Check(VisualBudget.For(-1, 30) == new VisualBudget(24, 30), "unknown mode at 30");
Check(VisualBudget.For(5, 160) == new VisualBudget(60, 30), "unknown mode at 160");

foreach (var (display, target, row) in new[] {
    (480,30,30), (144,60,60), (160,120,120), (30,120,30), (75,120,75),
    (0,30,30), (0,120,60), (160,-1,160), (160,999,160), (480,0,480) })
{
    for (int mode = 0; mode < 5; mode++)
    {
        var pair = cases[row][mode];
        var actual = VisualBudget.For(mode, display, target);
        Check(actual == new VisualBudget(pair[0], pair[1]), $"display={display}, target={target}, mode={mode}");
    }
}
Check(VisualBudget.For(4, 480).SpectrumHz == 48, "FFT ceiling");
Check(VisualBudget.For(0, 30).SpectrumHz == 24, "FFT on low refresh");

Console.WriteLine($"{cases.Count} rows, {checks} checks, {failures.Count} failures");
foreach (var failure in failures.Take(10)) Console.Error.WriteLine(failure);
return failures.Count == 0 ? 0 : 1;
