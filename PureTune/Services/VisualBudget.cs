namespace CloudLitePlayer.Services;

// 只调整歌词页装饰效果，逐字时间轴、音频和窗口动画保持独立。
internal readonly record struct VisualBudget(int RhythmHz, int FlowHz)
{
    // 频谱是输入样本，前端按实际间隔插值绘制，不必每次重绘都取 FFT。
    internal int SpectrumHz => Math.Min(RhythmHz, 48);

    internal static VisualBudget For(int profile, int animationHz, int targetFps = 0)
    {
        int limit = animationHz <= 0 ? 60 : Math.Min(animationHz, 480);
        if (targetFps is 30 or 60 or 120) limit = Math.Min(limit, targetFps);
        var (rhythm, flow) = profile switch
        {
            1 => (24, 12),
            2 => (45, 24),
            3 => (90, 45),
            4 => (limit, limit),
            _ => (limit switch { 30 => 24, 60 => 45, _ => 60 }, 30)
        };
        return new(Math.Min(limit, rhythm), Math.Min(limit, flow));
    }
}
