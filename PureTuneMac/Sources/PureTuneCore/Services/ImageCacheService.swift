import AppKit
import CryptoKit
import ImageIO

/// 主线程只持有缩略图和任务表；下载、解码、磁盘访问在隔离工作器中完成。
@MainActor
public final class ImageCacheService {
    public let paths: AppPaths
    private let small = NSCache<NSString, NSImage>()
    private let large = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<CGImage?, Never>] = [:]
    private let worker: ImageWorker
    private var generation = 0
    private var largeGeneration = 0
    public init(paths: AppPaths = AppPaths(), transport: any HTTPTransport = URLSessionTransport(), maximumConcurrentLoads: Int = 3) {
        self.paths = paths
        worker = ImageWorker(paths: paths, transport: transport, concurrency: max(1, maximumConcurrentLoads))
        small.countLimit = 20; small.totalCostLimit = 800_000
        large.countLimit = 4; large.totalCostLimit = 3_000_000
    }
    public func tryGetCached(_ url: String?, decodeSize: Int = 320) -> NSImage? {
        guard let url, !url.isEmpty else { return nil }
        let size = max(1, min(400, decodeSize))
        return (size <= 100 ? small : large).object(forKey: cacheKey(url, size) as NSString)
    }
    public func getImage(_ url: String?, decodeSize: Int = 320) async -> NSImage? {
        guard let url, !url.isEmpty, !Task.isCancelled else { return nil }
        let size = max(1, min(400, decodeSize)), key = cacheKey(url, max(1, min(400, decodeSize)))
        if let cached = tryGetCached(url, decodeSize: size) { return cached }
        let requestGeneration = generation, requestLargeGeneration = largeGeneration
        let task: Task<CGImage?, Never>
        if let existing = inFlight[key] { task = existing }
        else {
            task = Task { [worker] in await worker.load(url: Self.resizedURL(url, size), key: key, size: size) }
            inFlight[key] = task
        }
        let cg = await task.value
        if generation == requestGeneration { inFlight.removeValue(forKey: key) }
        guard !Task.isCancelled, let cg else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        if generation == requestGeneration && (size <= 100 || largeGeneration == requestLargeGeneration) {
            (size <= 100 ? small : large).setObject(image, forKey: key as NSString, cost: cg.width * cg.height * 4)
        }
        return image
    }
    public func trimMemory() { largeGeneration += 1; large.removeAllObjects() }
    public func clearLargePool() { trimMemory() }
    public func getDiskCacheStats() async -> (totalBytes: Int64, fileCount: Int) { await worker.stats() }
    @discardableResult
    public func clearDiskCache() async -> Int {
        generation += 1; largeGeneration += 1
        small.removeAllObjects(); large.removeAllObjects()
        for task in inFlight.values { task.cancel() }; inFlight.removeAll()
        return await worker.clear()
    }
    private func cacheKey(_ url: String, _ size: Int) -> String { Self.resizedURL(url, size) + "#\(size)" }
    private nonisolated static func resizedURL(_ url: String, _ size: Int) -> String {
        guard var parts = URLComponents(string: url), let host = parts.host,
              host == "music.126.net" || host.hasSuffix(".music.126.net") else { return url }
        var items = (parts.queryItems ?? []).filter { $0.name.lowercased() != "param" }
        items.append(URLQueryItem(name: "param", value: "\(size)y\(size)")); parts.queryItems = items
        return parts.url?.absoluteString ?? url
    }
}

private actor ImageWorker {
    private let paths: AppPaths
    private let http: APIHTTPClient
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var generation = 0
    init(paths: AppPaths, transport: any HTTPTransport, concurrency: Int) {
        self.paths = paths; self.limit = concurrency
        http = APIHTTPClient(transport: transport, referer: "", cookies: [:], domain: "localhost")
    }
    private func acquire() async {
        if active < limit { active += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { active -= 1 } else { waiters.removeFirst().resume() }
    }
    func load(url: String, key: String, size: Int) async -> CGImage? {
        await acquire(); defer { release() }
        guard !Task.isCancelled else { return nil }
        let started = generation
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = paths.covers.appendingPathComponent(hash + ".jpg")
        if let data = try? Data(contentsOf: file), let image = decode(data, size) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return image
        }
        var candidates = [url]
        if var parts = URLComponents(string: url), let host = parts.host, host.hasSuffix(".music.126.net") {
            for host in ["p1.music.126.net", "p2.music.126.net"] { parts.host = host; if let u = parts.url?.absoluteString, !candidates.contains(u) { candidates.append(u) } }
        } else { candidates.append(url) }
        for candidate in candidates {
            do {
                try Task.checkCancellation()
                let data = try await http.request(candidate).data
                guard let image = decode(data, size) else { continue }
                if !Task.isCancelled && generation == started {
                    let encoded = NSMutableData()
                    if let destination = CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil) {
                        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
                        if CGImageDestinationFinalize(destination) { try? DiskStore.write(encoded as Data, to: file) }
                    }
                    prune()
                }
                return image
            } catch { if Task.isCancelled { return nil } }
        }
        return nil
    }
    private func decode(_ data: Data, _ size: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: size, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
    private func files() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: paths.covers, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []).filter { $0.pathExtension == "jpg" } }
    private func prune() {
        let entries = files(); guard entries.count > 260 else { return }
        let sorted = entries.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }.sorted { $0.1 < $1.1 }
        for entry in sorted.prefix(entries.count - 180) { try? FileManager.default.removeItem(at: entry.0) }
    }
    func stats() -> (Int64, Int) {
        let entries = files()
        return (entries.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }, entries.count)
    }
    func clear() -> Int {
        generation += 1
        var count = 0
        for file in files() { if (try? FileManager.default.removeItem(at: file)) != nil { count += 1 } }
        return count
    }
}
