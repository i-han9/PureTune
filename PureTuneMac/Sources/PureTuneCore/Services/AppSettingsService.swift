import Foundation

public struct AppSettings: Codable, Hashable, Sendable {
    public var themePreset = "RosePaper"
    public var enableAmbientMotion = true
    public var enableLyricBlur = true
    public var ultraLowMemoryMode = false
    public var targetFps = 144
    public var pauseFadeMs = 650
    public var quality: AudioQuality = .exHigh
    public var qqQuality: AudioQuality = .exHigh
    public var showLyricsTranslation = true
    public var desktopLyricsOnMinimize: Bool?
    public var desktopLyricsClickThrough = false
    public var desktopLyricsStyle = "Immersive"
    public var desktopLyricsFontSize = 26.0
    public var desktopLyricsImmersiveFontSize = 22.0
    public var desktopLyricsOpacity = 0.92
    public var desktopLyricsWidth = 740.0
    public var desktopLyricsHeight = 152.0
    public var desktopLyricsImmersiveWidth = 460.0
    public var desktopLyricsImmersiveHeight = 360.0
    public var desktopLyricsLeft: Double?
    public var desktopLyricsTop: Double?
    public var showMenuBarControl = true
    public var immersiveLyricsFontSize = 29.0
    public init() {}
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case themePreset, enableAmbientMotion, enableLyricBlur, ultraLowMemoryMode, targetFps, pauseFadeMs, quality, qqQuality
        case showLyricsTranslation, desktopLyricsOnMinimize, desktopLyricsClickThrough, desktopLyricsStyle
        case desktopLyricsFontSize, desktopLyricsImmersiveFontSize, desktopLyricsOpacity, desktopLyricsWidth, desktopLyricsHeight
        case desktopLyricsImmersiveWidth, desktopLyricsImmersiveHeight, desktopLyricsLeft, desktopLyricsTop, showMenuBarControl
        case immersiveLyricsFontSize
    }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        themePreset = try c.decodeIfPresent(String.self, forKey: .themePreset) ?? themePreset
        enableAmbientMotion = try c.decodeIfPresent(Bool.self, forKey: .enableAmbientMotion) ?? enableAmbientMotion
        enableLyricBlur = try c.decodeIfPresent(Bool.self, forKey: .enableLyricBlur) ?? enableLyricBlur
        ultraLowMemoryMode = try c.decodeIfPresent(Bool.self, forKey: .ultraLowMemoryMode) ?? ultraLowMemoryMode
        targetFps = try c.decodeIfPresent(Int.self, forKey: .targetFps) ?? targetFps
        pauseFadeMs = try c.decodeIfPresent(Int.self, forKey: .pauseFadeMs) ?? pauseFadeMs
        quality = try c.decodeIfPresent(AudioQuality.self, forKey: .quality) ?? quality
        qqQuality = try c.decodeIfPresent(AudioQuality.self, forKey: .qqQuality) ?? qqQuality
        showLyricsTranslation = try c.decodeIfPresent(Bool.self, forKey: .showLyricsTranslation) ?? showLyricsTranslation
        desktopLyricsOnMinimize = try c.decodeIfPresent(Bool.self, forKey: .desktopLyricsOnMinimize)
        desktopLyricsClickThrough = try c.decodeIfPresent(Bool.self, forKey: .desktopLyricsClickThrough) ?? desktopLyricsClickThrough
        desktopLyricsStyle = try c.decodeIfPresent(String.self, forKey: .desktopLyricsStyle) ?? desktopLyricsStyle
        desktopLyricsFontSize = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsFontSize) ?? desktopLyricsFontSize
        desktopLyricsImmersiveFontSize = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsImmersiveFontSize) ?? desktopLyricsImmersiveFontSize
        desktopLyricsOpacity = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsOpacity) ?? desktopLyricsOpacity
        desktopLyricsWidth = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsWidth) ?? desktopLyricsWidth
        desktopLyricsHeight = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsHeight) ?? desktopLyricsHeight
        desktopLyricsImmersiveWidth = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsImmersiveWidth) ?? desktopLyricsImmersiveWidth
        desktopLyricsImmersiveHeight = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsImmersiveHeight) ?? desktopLyricsImmersiveHeight
        desktopLyricsLeft = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsLeft)
        desktopLyricsTop = try c.decodeIfPresent(Double.self, forKey: .desktopLyricsTop)
        showMenuBarControl = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarControl) ?? showMenuBarControl
        immersiveLyricsFontSize = try c.decodeIfPresent(Double.self, forKey: .immersiveLyricsFontSize) ?? immersiveLyricsFontSize
    }
}

public final class AppSettingsService: Sendable {
    public let paths: AppPaths
    private let lock = NSLock()
    public init(paths: AppPaths = AppPaths()) { self.paths = paths }
    public convenience init(rootDirectory: URL) { self.init(paths: AppPaths(rootDirectory: rootDirectory)) }
    public func load() -> AppSettings { lock.withLock { DiskStore.load(AppSettings.self, from: paths.settings) ?? AppSettings() } }
    public func save(_ settings: AppSettings) throws { try lock.withLock { try DiskStore.save(settings, to: paths.settings) } }
}
