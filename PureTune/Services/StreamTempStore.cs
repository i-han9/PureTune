using System.Globalization;
using System.IO;
using CloudLitePlayer.Models;

namespace CloudLitePlayer.Services;

// 绝不枚举或删除用户自定义缓存根目录本身的文件（包括旧版 stream_*），只操作专属子目录内由本程序生成的缓冲文件。
internal static class StreamTempStore
{
    internal readonly record struct Info(int Files, long Bytes, int Removed, int Skipped);

    private static string Subdirectory(string root, MusicSource source) =>
        Path.Combine(Path.GetFullPath(root), source switch
        {
            MusicSource.Netease => "PureTune.Netease.Streams.v2",
            MusicSource.QQ => "PureTune.QQ.Streams.v2",
            _ => throw new ArgumentOutOfRangeException(nameof(source))
        });

    private const string Marker = ".puretune-owner";
    internal static readonly object Gate = new();
    private static readonly HashSet<string> Active = new(StringComparer.OrdinalIgnoreCase);
    private static readonly HashSet<string> Retired = new(StringComparer.OrdinalIgnoreCase);

    private static bool Verified(DirectoryInfo folder)
    {
        if ((folder.Attributes & FileAttributes.ReparsePoint) != 0) return false;
        var marker = new FileInfo(Path.Combine(folder.FullName, Marker));
        return marker.Exists && (marker.Attributes & FileAttributes.ReparsePoint) == 0 &&
            marker.Length <= 128 && File.ReadAllText(marker.FullName) == folder.Name;
    }

    internal static string Prepare(string root, MusicSource source)
    {
        lock (Gate)
        {
            var dir = new DirectoryInfo(Subdirectory(root, source));
            if (!dir.Exists)
            {
                // Publish an already marked directory. Never stamp an existing user folder.
                string staging = dir.FullName + "." + Guid.NewGuid().ToString("N");
                Directory.CreateDirectory(staging);
                try
                {
                    File.WriteAllText(Path.Combine(staging, Marker), dir.Name);
                    for (int attempt = 0; ; attempt++)
                    {
                        try { Directory.Move(staging, dir.FullName); break; }
                        catch (IOException) when (attempt < 3 && !Directory.Exists(dir.FullName))
                        { Thread.Sleep(20 * (attempt + 1)); }
                    }
                }
                finally
                {
                    if (Directory.Exists(staging))
                    {
                        File.Delete(Path.Combine(staging, Marker));
                        Directory.Delete(staging);
                    }
                }
                dir.Refresh();
            }
            if (!Verified(dir)) throw new IOException("未确认临时文件目录归属");
            Inspect(root, source, DateTime.UtcNow.AddMinutes(-30));
            return dir.FullName;
        }
    }

    // Keep the token from before creation until the consumer releases playback/prefetch.
    internal sealed class Lease : IDisposable
    {
        public string FilePath { get; }
        internal Lease(string path)
        {
            FilePath = Path.GetFullPath(path);
            lock (Gate) if (!Active.Add(FilePath)) throw new IOException("缓冲正在使用");
        }
        public void Dispose()
        {
            lock (Gate)
            {
                if (!Active.Remove(FilePath)) return;
                // Release an old root only after its last pending or playing file.
                RetryRetired();
            }
        }
    }

    internal static void Switched(string previous, string current)
    {
        lock (Gate)
        {
            Retired.Remove(current);
            if (!StringComparer.OrdinalIgnoreCase.Equals(previous, current)) Retired.Add(previous);
        }
    }

    internal static void RetryRetired()
    {
        lock (Gate)
        {
            foreach (var root in Retired.ToArray())
            {
                if (StringComparer.OrdinalIgnoreCase.Equals(root, AppSettingsService.ActiveAudioTempCacheDir)) continue;
                var ne = Inspect(root, MusicSource.Netease, DateTime.MaxValue);
                var qq = Inspect(root, MusicSource.QQ, DateTime.MaxValue);
                if (ne.Skipped + qq.Skipped + ne.Files + qq.Files == 0 &&
                    !Active.Any(p => StringComparer.OrdinalIgnoreCase.Equals(Path.GetDirectoryName(Path.GetDirectoryName(p)), root)))
                    Retired.Remove(root);
            }
        }
    }

    internal static bool Owns(string name)
    {
        if (!name.StartsWith("stream_", StringComparison.Ordinal) ||
            Path.GetExtension(name) is not (".flac" or ".mp3" or ".m4a" or ".ogg")) return false;
        var stem = Path.GetFileNameWithoutExtension(name).AsSpan(7);
        int split = stem.IndexOf('_');
        return split > 0 && long.TryParse(stem[..split], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out _)
            && stem.Length == split + 33 && Guid.TryParseExact(stem[(split + 1)..], "N", out _);
    }

    // A null cutoff only reports usage. Open files are left for the next cleanup.
    internal static Info Inspect(string root, MusicSource source, DateTime? before = null,
        IReadOnlySet<string>? protectedPaths = null)
    {
        lock (Gate) return InspectLocked(root, source, before, protectedPaths);
    }

    private static Info InspectLocked(string root, MusicSource source, DateTime? before,
        IReadOnlySet<string>? protectedPaths)
    {
        int files = 0, removed = 0, skipped = 0;
        long bytes = 0;
        try
        {
            var dir = new DirectoryInfo(Subdirectory(root, source));
            if (!dir.Exists) return default;
            if (!Verified(dir)) return new(0, 0, 0, 1);
            foreach (var file in dir.EnumerateFiles("stream_*", SearchOption.TopDirectoryOnly))
            {
                try
                {
                    if (!Owns(file.Name) || (file.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    if (before is { } limit && file.LastWriteTimeUtc < limit && !Active.Contains(file.FullName) && protectedPaths?.Contains(file.FullName) != true)
                    {
                        using var handle = new FileStream(file.FullName, FileMode.Open, FileAccess.ReadWrite,
                            FileShare.None, 1, FileOptions.DeleteOnClose);
                        removed++;
                    }
                    else
                    {
                        bytes += file.Length;
                        files++;
                    }
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { skipped++; }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            skipped++;
        }
        return new(files, bytes, removed, skipped);
    }
}
