using System.Windows;
using System.Windows.Controls;
using CloudLitePlayer.Models;
using CloudLitePlayer.Services;

namespace CloudLitePlayer;

public partial class MainWindow
{
    private int _streamUsageVersion;

    private HashSet<string> ActiveStreamPaths() => _bufferedAudio
        .Where(pair => pair.Key == _audioPrefetchKey ||
            (_player.CurrentTrack is { } current && pair.Key.IsTrack(current)))
        .Select(pair => pair.Value.Path)
        .ToHashSet(StringComparer.OrdinalIgnoreCase);

    private void CleanPreviousStreamRoot(string previous)
    {
        if (string.Equals(previous, AppSettingsService.ActiveAudioTempCacheDir, StringComparison.OrdinalIgnoreCase)) return;
        var keep = ActiveStreamPaths();
        _ = Task.Run(() =>
        {
            StreamTempStore.Inspect(previous, MusicSource.Netease, DateTime.MaxValue, keep);
            StreamTempStore.Inspect(previous, MusicSource.QQ, DateTime.MaxValue, keep);
        });
    }

    private async Task RefreshStreamUsageAsync(string root)
    {
        if (NeteaseStreamUsage == null || QQStreamUsage == null) return;
        int version = ++_streamUsageVersion;
        var (netease, qq) = await Task.Run(() => (
            StreamTempStore.Inspect(root, MusicSource.Netease),
            StreamTempStore.Inspect(root, MusicSource.QQ)));
        if (_isReallyExiting || version != _streamUsageVersion || root != AppSettingsService.ActiveAudioTempCacheDir) return;
        static string Summary(string platform, StreamTempStore.Info data) =>
            $"{platform} · {data.Files} 个临时文件 · {data.Bytes / 1048576d:0.##} MB" +
            (data.Skipped > 0 ? " · 部分文件无法访问" : "");
        NeteaseStreamUsage.Text = Summary("网易云", netease);
        QQStreamUsage.Text = Summary("QQ 音乐", qq);
    }

    private async void CleanStreams_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string tag } button || tag is not ("QQ" or "Netease")) return;
        string root = AppSettingsService.ActiveAudioTempCacheDir;
        var source = tag == "QQ" ? MusicSource.QQ : MusicSource.Netease;
        button.IsEnabled = false;
        try
        {
            var keep = ActiveStreamPaths();
            var result = await Task.Run(() => StreamTempStore.Inspect(root, source, DateTime.MaxValue, keep));
            if (_isReallyExiting || root != AppSettingsService.ActiveAudioTempCacheDir) return;
            ShowToast($"已清理 {result.Removed} 个临时文件" + (result.Skipped > 0 ? "，已跳过占用或不可访问的项目" : ""));
            await RefreshStreamUsageAsync(root);
        }
        finally { button.IsEnabled = true; }
    }
}
