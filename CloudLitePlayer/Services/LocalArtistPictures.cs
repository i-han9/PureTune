using System.IO;
using System.Security.Cryptography;
using System.Text;
using CloudLitePlayer.Models;

namespace CloudLitePlayer.Services;

// Resolve visible singer cards only. The existing image cache owns the actual bitmaps.
internal sealed class LocalArtistPictures(QQMusicApiClient qq, NeteaseApiClient netease, ImageCacheService images)
{
    private readonly SemaphoreSlim _gate = new(3, 3);

    public async Task<string?> LookupAsync(string name, MusicSource preferred, CancellationToken ct)
    {
        if (name is "未知艺术家" or "未知歌手" or "群星" or "Various Artists" || name.Length is 0 or > 100) return null;
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            string key = LocalMusicCatalog.Key(name);
            string dir = Path.Combine(AppPaths.DataDirectory, "LocalArtists");
            string file = Path.Combine(dir, Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(key))) + ".url.txt");
            async Task<bool> Usable(string url)
            {
                if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme != "https" ||
                    !(uri.Host.EndsWith(".gtimg.cn", StringComparison.OrdinalIgnoreCase) ||
                      uri.Host.EndsWith(".qq.com", StringComparison.OrdinalIgnoreCase) ||
                      uri.Host.EndsWith(".126.net", StringComparison.OrdinalIgnoreCase))) return false;
                return await images.GetImageAsync(url, 320, ct).ConfigureAwait(false) is { PixelWidth: > 0 };
            }
            try
            {
                if (File.Exists(file) && new FileInfo(file).Length < 4096)
                {
                    string existing = await File.ReadAllTextAsync(file, ct).ConfigureAwait(false);
                    if (await Usable(existing).ConfigureAwait(false)) return existing;
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }

            foreach (var source in preferred == MusicSource.QQ
                         ? new[] { MusicSource.QQ, MusicSource.Netease }
                         : new[] { MusicSource.Netease, MusicSource.QQ })
            {
                ct.ThrowIfCancellationRequested();
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromSeconds(6));
                try
                {
                    var matches = source == MusicSource.QQ
                        ? await qq.SearchArtistsAsync(name, ct: timeout.Token).ConfigureAwait(false)
                        : (await netease.GetSearchSuggestAsync(name, timeout.Token).ConfigureAwait(false)).Artists;
                    foreach (var match in matches.Where(m => LocalMusicCatalog.Key(m.Name) == key))
                    {
                        if (!await Usable(match.AvatarUrl).ConfigureAwait(false)) continue;
                        try
                        {
                            Directory.CreateDirectory(dir);
                            await File.WriteAllTextAsync(file, match.AvatarUrl, ct).ConfigureAwait(false);
                        }
                        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
                        return match.AvatarUrl;
                    }
                }
                catch (Exception) when (!ct.IsCancellationRequested) { }
            }
            return null;
        }
        finally { _gate.Release(); }
    }
}
