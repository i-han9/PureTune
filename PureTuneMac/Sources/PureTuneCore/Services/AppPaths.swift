import Foundation

public struct AppPaths: Sendable {
    public let applicationSupport: URL
    public let caches: URL
    public var settings: URL { applicationSupport.appendingPathComponent("settings.json") }
    public var neteaseSession: URL { applicationSupport.appendingPathComponent("netease_session.json") }
    public var qqCookie: URL { applicationSupport.appendingPathComponent("qq_cookie.txt") }
    public var qqProfile: URL { applicationSupport.appendingPathComponent("qq_profile.json") }
    public var startupCache: URL { applicationSupport.appendingPathComponent("startup_cache.json") }
    public var playlists: URL { applicationSupport.appendingPathComponent("playlists", isDirectory: true) }
    public var covers: URL { caches.appendingPathComponent("covers", isDirectory: true) }
    /// 自定义根目录同时隔离设置和缓存；不访问真实用户目录。
    public init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            applicationSupport = rootDirectory.appendingPathComponent("Application Support/PureTune", isDirectory: true)
            caches = rootDirectory.appendingPathComponent("Caches/PureTune", isDirectory: true)
        } else {
            let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
            applicationSupport = library.appendingPathComponent("Application Support/PureTune", isDirectory: true)
            caches = library.appendingPathComponent("Caches/PureTune", isDirectory: true)
        }
    }
    public func createDirectories() throws {
        for directory in [applicationSupport, caches, playlists, covers] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
    @discardableResult
    public func cleanupTemporaryAudio(now: Date = Date(), protecting: Set<URL> = []) throws -> Int {
        try StreamFileRegistry.shared.cleanup(in: caches, before: now.addingTimeInterval(-1800), protecting: protecting)
    }
    public func makeStreamURL(songId: Int64, extension ext: String) -> URL {
        let safeExtension = ["mp3", "flac", "m4a", "ogg", "wav", "aiff"].contains(ext.lowercased()) ? ext.lowercased() : "mp3"
        return caches.appendingPathComponent("stream_\(songId)_\(UUID().uuidString).\(safeExtension)")
    }
}

/// 文件登记和清理共用互斥锁，使用引用计数保护多个播放器持有的文件。
public final class StreamFileRegistry: @unchecked Sendable {
    public static let shared = StreamFileRegistry()
    private let lock = NSLock()
    private var references: [URL: Int] = [:]
    public init() {}
    public func retain(_ url: URL) {
        guard url.isFileURL else { return }
        lock.withLock { references[url.standardizedFileURL.resolvingSymlinksInPath(), default: 0] += 1 }
    }
    public func release(_ url: URL) {
        guard url.isFileURL else { return }
        lock.withLock {
            let key = url.standardizedFileURL.resolvingSymlinksInPath()
            if let count = references[key], count > 1 { references[key] = count - 1 } else { references.removeValue(forKey: key) }
        }
    }
    public func isRetained(_ url: URL) -> Bool { lock.withLock { references[url.standardizedFileURL.resolvingSymlinksInPath()] != nil } }
    fileprivate func cleanup(in directory: URL, before: Date, protecting: Set<URL>) throws -> Int {
        try lock.withLock {
            guard FileManager.default.fileExists(atPath: directory.path) else { return 0 }
            let protected = Set(protecting.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            var removed = 0
            for file in files where file.lastPathComponent.hasPrefix("stream_") {
                let key = file.standardizedFileURL.resolvingSymlinksInPath()
                guard references[key] == nil, !protected.contains(key) else { continue }
                let values = try file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
                if values.isRegularFile == true, values.isSymbolicLink != true, let date = values.contentModificationDate, date < before {
                    try FileManager.default.removeItem(at: file); removed += 1
                }
            }
            return removed
        }
    }
}

enum DiskStore {
    static func write(_ data: Data, to url: URL, privateFile: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        if privateFile { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    }
    static func save<T: Encodable>(_ value: T, to url: URL, privateFile: Bool = false) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try write(encoder.encode(value), to: url, privateFile: privateFile)
    }
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? { try? JSONDecoder().decode(type, from: Data(contentsOf: url)) }
}
