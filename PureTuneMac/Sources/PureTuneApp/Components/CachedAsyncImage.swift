import SwiftUI
import AppKit
import PureTuneCore

/// 基于 ImageCacheService（内存双池 + 磁盘缩略图缓存 + 并发限流）的高帧率异步图片视图
public struct CachedAsyncImage<Placeholder: View>: View {
    public let url: String
    public let decodeSize: Int
    public let cache: ImageCacheService
    public let contentMode: ContentMode
    @ViewBuilder public let placeholder: () -> Placeholder

    @State private var loadedImage: NSImage?

    public init(
        url: String,
        decodeSize: Int = 240,
        cache: ImageCacheService,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.decodeSize = decodeSize
        self.cache = cache
        self.contentMode = contentMode
        self.placeholder = placeholder
    }

    public var body: some View {
        Group {
            if let img = loadedImage ?? cache.tryGetCached(url, decodeSize: decodeSize) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: "\(url)#\(decodeSize)") {
            guard !url.isEmpty else {
                loadedImage = nil
                return
            }
            if let hit = cache.tryGetCached(url, decodeSize: decodeSize) {
                loadedImage = hit
                return
            }
            loadedImage = await cache.getImage(url, decodeSize: decodeSize)
        }
    }
}

/// 从 App Bundle 或 SwiftPM Bundle.module 安全读取内置平台图标资源
public enum BundleIconLoader {
    public static func image(named name: String) -> NSImage? {
        let candidates: [Bundle] = [
            Bundle.main,
            Bundle(for: BundleToken.self)
        ] + Bundle.allBundles

        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension.isEmpty ? "png" : (name as NSString).pathExtension

        for bundle in candidates {
            if let url = bundle.url(forResource: base, withExtension: ext),
               let img = NSImage(contentsOf: url) {
                return img
            }
        }
        // 兼容开发期直接运行可执行文件旁的 *.bundle
        let execDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        if let items = try? FileManager.default.contentsOfDirectory(at: execDir, includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "bundle" {
                if let b = Bundle(url: item),
                   let u = b.url(forResource: base, withExtension: ext),
                   let img = NSImage(contentsOf: u) {
                    return img
                }
            }
        }
        return nil
    }

    private final class BundleToken {}
}
