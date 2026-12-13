using System.Collections.Concurrent;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Media.Imaging;

namespace CloudLitePlayer.Services;

/// <summary>
/// Dual-pool bounded LRU RAM cache (tiny thumbnails vs. large covers) + disk cache + in-flight deduplication.
/// Keeps total image RAM under ~4 MB while making artwork loads fast and responsive.
/// </summary>
public sealed class ImageCacheService : IDisposable
{
    private readonly HttpClient _http;
    private readonly HttpClient _directHttp;
    private readonly string _diskCacheDir;

    // Three-tier bounded LRU RAM pools:
    // 1) Small (<=100px, e.g. 64x64 track/sidebar thumbnails): 300 entries (~4.8 MB max) -> 0ms instant playlist switch!
    // 2) Medium (101..360px, e.g. 200px home cards & playlist hero covers): 48 entries (~7.5 MB max, cleared on minimize)
    // 3) Large (>360px, e.g. 800px HD lyrics covers): 4 entries (~10 MB max, cleared on minimize)
    private readonly Dictionary<string, LinkedListNode<(string Key, BitmapImage Image)>> _smallMap = new();
    private readonly LinkedList<(string Key, BitmapImage Image)> _smallLru = new();
    private const int MaxSmallEntries = 300;

    private readonly Dictionary<string, LinkedListNode<(string Key, BitmapImage Image)>> _mediumMap = new();
    private readonly LinkedList<(string Key, BitmapImage Image)> _mediumLru = new();
    private const int MaxMediumEntries = 48;

    private readonly Dictionary<string, LinkedListNode<(string Key, BitmapImage Image)>> _largeMap = new();
    private readonly LinkedList<(string Key, BitmapImage Image)> _largeLru = new();
    private const int MaxLargeEntries = 4;

    /// <summary>封面解码上限：800px，确保沉浸歌词页 / 纯享模式与 2K/4K 高分屏下封面锐利清晰，配合 MaxLargeEntries=4 严控内存。</summary>
    private const int MaxDecodeSize = 800;

    private readonly ConcurrentDictionary<string, Task<BitmapImage?>> _inFlight = new();
    private readonly SemaphoreSlim _decodeGate = new(3, 3);
    private readonly object _lock = new();

    private static readonly string CoverDirectory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "CloudLitePlayer", "covers");
    private const string EmbeddedPrefix = "embedded:";

    // Called by the background library scan. Deduplicate artwork across an album
    // without retaining image bytes in each row or writing one file per size.
    internal static string CacheEmbeddedCover(byte[]? bytes)
    {
        if (bytes == null || bytes.Length == 0) return string.Empty;
        string key = EmbeddedPrefix + Convert.ToHexString(SHA256.HashData(bytes));
        string file = Path.Combine(CoverDirectory, $"{HashKey(key)}.jpg");
        try
        {
            Directory.CreateDirectory(CoverDirectory);
            if (!File.Exists(file) || new FileInfo(file).Length != bytes.Length)
                File.WriteAllBytes(file, bytes);
            return key;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return string.Empty;
        }
    }

    public ImageCacheService()
    {
        _diskCacheDir = CoverDirectory;
        Directory.CreateDirectory(_diskCacheDir);

        var handler = new SocketsHttpHandler
        {
            UseProxy = true,
            ConnectTimeout = TimeSpan.FromSeconds(4),
            PooledConnectionLifetime = TimeSpan.FromMinutes(2),
            PooledConnectionIdleTimeout = TimeSpan.FromSeconds(30),
            MaxConnectionsPerServer = 6,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        };
        _http = new HttpClient(handler)
        {
            Timeout = TimeSpan.FromSeconds(6)
        };
        _http.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");

        // 直连兜底客户端（UseProxy = false）：当系统代理拒连/重置/超时国内音乐 CDN 时自动绕过代理拉取封面
        var directHandler = new SocketsHttpHandler
        {
            UseProxy = false,
            ConnectTimeout = TimeSpan.FromSeconds(4),
            PooledConnectionLifetime = TimeSpan.FromMinutes(2),
            PooledConnectionIdleTimeout = TimeSpan.FromSeconds(30),
            MaxConnectionsPerServer = 6,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        };
        _directHttp = new HttpClient(directHandler)
        {
            Timeout = TimeSpan.FromSeconds(6)
        };
        _directHttp.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
        _ = Task.Run(PruneDiskCacheIfOversized);
    }

    /// <summary>后台低优先级修剪封面磁盘缓存：超过 800 张时只清理最久未访问的旧图，长期使用不膨胀磁盘。</summary>
    private void PruneDiskCacheIfOversized()
    {
        try
        {
            var files = new DirectoryInfo(_diskCacheDir).GetFiles("*.jpg");
            if (files.Length <= 800)
                return;

            Array.Sort(files, (a, b) => a.LastWriteTimeUtc.CompareTo(b.LastWriteTimeUtc));
            int removeCount = files.Length - 600;
            for (int i = 0; i < removeCount; i++)
            {
                try { files[i].Delete(); } catch { }
            }
        }
        catch { }
    }

    private (Dictionary<string, LinkedListNode<(string Key, BitmapImage Image)>> Map,
             LinkedList<(string Key, BitmapImage Image)> Lru,
             int Limit) SelectPool(int decodeSize)
    {
        if (decodeSize <= 100) return (_smallMap, _smallLru, MaxSmallEntries);
        if (decodeSize <= 360) return (_mediumMap, _mediumLru, MaxMediumEntries);
        return (_largeMap, _largeLru, MaxLargeEntries);
    }

    public BitmapImage? TryGetCached(string? url, int decodeSize = 320)
    {
        if (string.IsNullOrWhiteSpace(url))
            return null;

        decodeSize = Math.Min(decodeSize, MaxDecodeSize);
        var cacheKey = $"{AppendResizeParam(url, decodeSize)}#{decodeSize}";

        lock (_lock)
        {
            var (map, lru, _) = SelectPool(decodeSize);
            if (map.TryGetValue(cacheKey, out var node))
            {
                lru.Remove(node);
                lru.AddFirst(node);
                return node.Value.Image;
            }
        }
        return null;
    }

    public Task<BitmapImage?> GetImageAsync(string? url, int decodeSize = 320, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(url))
            return Task.FromResult<BitmapImage?>(null);

        decodeSize = Math.Min(decodeSize, MaxDecodeSize);

        var ramHit = TryGetCached(url, decodeSize);
        if (ramHit != null)
            return Task.FromResult<BitmapImage?>(ramHit);

        var sizedUrl = AppendResizeParam(url, decodeSize);
        var cacheKey = $"{sizedUrl}#{decodeSize}";

        // Deduplicate concurrent requests for the same cover
        var task = _inFlight.GetOrAdd(cacheKey, _ => FetchAndDecodeCoreAsync(sizedUrl, cacheKey, decodeSize));
        return ct.CanBeCanceled ? task.WaitAsync(ct) : task;
    }

    private async Task<BitmapImage?> FetchAndDecodeCoreAsync(string sizedUrl, string cacheKey, int decodeSize)
    {
        try
        {
            bool embedded = sizedUrl.StartsWith(EmbeddedPrefix, StringComparison.Ordinal);
            var diskFile = Path.Combine(_diskCacheDir, $"{HashKey(embedded ? sizedUrl : cacheKey)}.jpg");
            byte[]? bytes = null;

            if (File.Exists(diskFile))
            {
                try { bytes = await File.ReadAllBytesAsync(diskFile); }
                catch { bytes = null; }
            }

            if (bytes == null || bytes.Length == 0)
            {
                if (embedded) return null;
                bytes = await DownloadWithRetryAsync(sizedUrl);
                if (bytes == null || bytes.Length == 0)
                    return null;
                _ = SaveToDiskAsync(diskFile, bytes);
            }

            await _decodeGate.WaitAsync().ConfigureAwait(false);
            BitmapImage bmp;
            try
            {
                bmp = await Task.Run(() => DecodeBitmap(bytes, decodeSize)).ConfigureAwait(false);
            }
            finally
            {
                _decodeGate.Release();
            }
            lock (_lock)
            {
                var (map, lru, limit) = SelectPool(decodeSize);

                if (!map.ContainsKey(cacheKey))
                {
                    var node = lru.AddFirst((cacheKey, bmp));
                    map[cacheKey] = node;
                    while (lru.Count > limit)
                    {
                        var last = lru.Last!;
                        map.Remove(last.Value.Key);
                        lru.RemoveLast();
                    }
                }
            }
            return bmp;
        }
        catch
        {
            return null;
        }
        finally
        {
            _inFlight.TryRemove(cacheKey, out _);
        }
    }

    private async Task<byte[]?> DownloadWithRetryAsync(string sizedUrl)
    {
        // NetEase/QQ CDN 节点容错 + 代理/直连双通道兜底：
        // 先走默认系统代理尝试首选节点；若挂代理后超时/断连，立即自动切直连通道重试，防止封面卡在上一首。
        var candidates = BuildCdnCandidates(sizedUrl);

        // 1) 首选走系统代理（或无代理直连）
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(4.0));
            var data = await _http.GetByteArrayAsync(candidates[0], cts.Token);
            if (data.Length > 0)
                return data;
        }
        catch { }

        // 2) 优先用直连绕过不稳定代理，依次尝试全部 CDN 备选节点
        foreach (var url in candidates)
        {
            try
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(4.5));
                var data = await _directHttp.GetByteArrayAsync(url, cts.Token);
                if (data.Length > 0)
                    return data;
            }
            catch { }
        }

        // 3) 若用户必须走代理才能出网，再用代理通道尝试剩余备选节点
        for (int i = 1; i < candidates.Count; i++)
        {
            try
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(4.5));
                var data = await _http.GetByteArrayAsync(candidates[i], cts.Token);
                if (data.Length > 0)
                    return data;
            }
            catch { }
        }

        return null;
    }

    private static List<string> BuildCdnCandidates(string url)
    {
        var list = new List<string>(3) { url };
        if (url.Contains(".music.126.net", StringComparison.OrdinalIgnoreCase))
        {
            var alt1 = SwapCdnHost(url, "p1.music.126.net");
            var alt2 = SwapCdnHost(url, "p2.music.126.net");
            if (!string.Equals(alt1, url, StringComparison.OrdinalIgnoreCase)) list.Add(alt1);
            if (!string.Equals(alt2, url, StringComparison.OrdinalIgnoreCase)) list.Add(alt2);
            if (list.Count < 3) list.Add(url);
        }
        else
        {
            list.Add(url);
        }
        return list;
    }

    private static string SwapCdnHost(string url, string targetHost)
    {
        try
        {
            var ub = new UriBuilder(url) { Host = targetHost };
            return ub.Uri.ToString();
        }
        catch
        {
            return url;
        }
    }

    private static BitmapImage DecodeBitmap(byte[] bytes, int decodeSize)
    {
        var bmp = new BitmapImage();
        using var ms = new MemoryStream(bytes);
        bmp.BeginInit();
        bmp.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
        bmp.CacheOption = BitmapCacheOption.OnLoad;
        bmp.DecodePixelWidth = decodeSize;
        bmp.StreamSource = ms;
        bmp.EndInit();
        bmp.Freeze();
        return bmp;
    }

    private static async Task SaveToDiskAsync(string path, byte[] bytes)
    {
        try { await File.WriteAllBytesAsync(path, bytes); }
        catch { }
    }

    private static string HashKey(string input)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(input));
        return Convert.ToHexString(hash.AsSpan(0, 10)).ToLowerInvariant();
    }

    private static string AppendResizeParam(string url, int size)
    {
        if (url.Contains("music.126.net", StringComparison.OrdinalIgnoreCase))
        {
            int idx = url.IndexOf("?param=", StringComparison.OrdinalIgnoreCase);
            if (idx >= 0) url = url[..idx];
            var sep = url.Contains('?') ? "&" : "?";
            return $"{url}{sep}param={size}y{size}";
        }
        if (size >= 600 && url.Contains("y.gtimg.cn", StringComparison.OrdinalIgnoreCase))
        {
            if (url.Contains("T002R300x300M000", StringComparison.OrdinalIgnoreCase))
                return url.Replace("T002R300x300M000", "T002R800x800M000", StringComparison.OrdinalIgnoreCase);
            if (url.Contains("T002R500x500M000", StringComparison.OrdinalIgnoreCase))
                return url.Replace("T002R500x500M000", "T002R800x800M000", StringComparison.OrdinalIgnoreCase);
        }
        return url;
    }

    /// <summary>
    /// 最小化时把大封面池整个丢掉（小缩略图留着，恢复窗口时列表不闪白）。
    /// 大封面是 RAM 里最大的一块，重进歌词页/切歌时从磁盘缓存重建，代价很低。
    /// </summary>
    public void ClearLargePool()
    {
        lock (_lock)
        {
            _mediumMap.Clear();
            _mediumLru.Clear();
            _largeMap.Clear();
            _largeLru.Clear();
        }
    }

    public (long TotalBytes, int FileCount) GetDiskCacheStats()
    {
        try
        {
            if (!Directory.Exists(_diskCacheDir))
                return (0, 0);
            var files = new DirectoryInfo(_diskCacheDir).GetFiles("*.jpg");
            long total = 0;
            foreach (var f in files) total += f.Length;
            return (total, files.Length);
        }
        catch
        {
            return (0, 0);
        }
    }

    public int ClearDiskCache()
    {
        int removed = 0;
        try
        {
            lock (_lock)
            {
                _smallMap.Clear();
                _smallLru.Clear();
                _mediumMap.Clear();
                _mediumLru.Clear();
                _largeMap.Clear();
                _largeLru.Clear();
            }

            if (Directory.Exists(_diskCacheDir))
            {
                foreach (var f in new DirectoryInfo(_diskCacheDir).GetFiles("*.jpg"))
                {
                    try { f.Delete(); removed++; } catch { }
                }
            }
        }
        catch { }
        return removed;
    }

    public void Dispose()
    {
        _http.Dispose();
        _directHttp.Dispose();
        _decodeGate.Dispose();
    }
}
