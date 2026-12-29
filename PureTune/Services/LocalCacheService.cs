using System.IO;
using System.Text.Json;
using CloudLitePlayer.Models;

namespace CloudLitePlayer.Services;

public class StartupCacheData
{
    public UserProfile? User { get; set; }
    public List<PlaylistItem> UserPlaylists { get; set; } = [];
    public List<PlaylistItem> DiscoverPlaylists { get; set; } = [];
    public List<PlaylistItem> TopLists { get; set; } = [];
    public List<TrackItem> NewSongs { get; set; } = [];
    public List<long> LikedSongIds { get; set; } = [];
    public TrackItem? LastPlayedTrack { get; set; }
    public List<TrackItem> LastQueue { get; set; } = [];
    public long LastLikedPlaylistId { get; set; }
    public string LastQueueSourceName { get; set; } = string.Empty;
}

/// <summary>
/// Tiny local JSON cache so app startup renders user playlists and discover page instantaneously (0ms wait),
/// while fresh data refreshes silently in the background.
/// </summary>
public static class LocalCacheService
{
    private static readonly string BaseDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "CloudLitePlayer");

    private static readonly string CachePath = Path.Combine(BaseDir, "startup_cache.json");
    private static readonly string PlaylistsDir = Path.Combine(BaseDir, "playlists");
    private static readonly object IoLock = new();

    public static StartupCacheData? Load()
    {
        try
        {
            if (!File.Exists(CachePath))
                return null;
            string json;
            lock (IoLock)
                json = File.ReadAllText(CachePath);
            return JsonSerializer.Deserialize<StartupCacheData>(json);
        }
        catch
        {
            return null;
        }
    }

    public static void Save(StartupCacheData data)
    {
        try
        {
            Directory.CreateDirectory(BaseDir);
            var json = JsonSerializer.Serialize(data);
            lock (IoLock)
                File.WriteAllText(CachePath, json);
        }
        catch { }
    }

    public static List<TrackItem>? LoadPlaylistTracks(string cacheKey)
    {
        try
        {
            var path = Path.Combine(PlaylistsDir, $"{cacheKey}.json");
            if (!File.Exists(path))
                return null;
            var json = File.ReadAllText(path);
            return JsonSerializer.Deserialize<List<TrackItem>>(json);
        }
        catch
        {
            return null;
        }
    }

    public static void SavePlaylistTracks(string cacheKey, List<TrackItem> tracks)
    {
        try
        {
            Directory.CreateDirectory(PlaylistsDir);
            var path = Path.Combine(PlaylistsDir, $"{cacheKey}.json");
            File.WriteAllText(path, JsonSerializer.Serialize(tracks));
        }
        catch { }
    }

    public static void InvalidatePlaylistTracks(string cacheKey)
    {
        try
        {
            var path = Path.Combine(PlaylistsDir, $"{cacheKey}.json");
            if (File.Exists(path))
                File.Delete(path);
        }
        catch { }
    }
}
