import Foundation
import CryptoKit

public struct StartupCacheData: Codable, Hashable, Sendable {
    public var user: UserProfile?
    public var userPlaylists: [PlaylistItem] = []
    public var discoverPlaylists: [PlaylistItem] = []
    public var topLists: [PlaylistItem] = []
    public var newSongs: [TrackItem] = []
    public var likedSongIds: [Int64] = []
    public var lastPlayedTrack: TrackItem?
    public var lastQueue: [TrackItem] = []
    public var lastQueueSourceName = ""
    public init() {}
}

public final class LocalCacheService: Sendable {
    public let paths: AppPaths
    private let lock = NSLock()
    public init(paths: AppPaths = AppPaths()) { self.paths = paths }
    public convenience init(rootDirectory: URL) { self.init(paths: AppPaths(rootDirectory: rootDirectory)) }
    public func load() -> StartupCacheData? { lock.withLock { DiskStore.load(StartupCacheData.self, from: paths.startupCache) } }
    public func save(_ data: StartupCacheData) throws { try lock.withLock { try DiskStore.save(data, to: paths.startupCache) } }
    public func loadPlaylistTracks(cacheKey: String) -> [TrackItem]? {
        lock.withLock { DiskStore.load([TrackItem].self, from: playlistURL(cacheKey)) }
    }
    public func savePlaylistTracks(cacheKey: String, tracks: [TrackItem]) throws {
        try lock.withLock { try DiskStore.save(tracks, to: playlistURL(cacheKey)) }
    }
    private func playlistURL(_ key: String) -> URL {
        // 使用摘要避免音源编号或外部输入造成路径穿越。
        paths.playlists.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".json")
    }
}
