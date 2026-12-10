import AppKit
import CoreGraphics

@MainActor
public final class LowPowerMonitor {
    public private(set) var isLowPowerActive = false
    public var onChange: ((Bool) -> Void)?
    public let delay: TimeInterval
    private weak var window: NSWindow?
    private weak var imageCache: ImageCacheService?
    private var pending: Task<Void, Never>?
    private let observers = LowPowerObservationLifetime()
    private var wantsLowPower = false
    public init(window: NSWindow? = nil, imageCache: ImageCacheService? = nil, delay: TimeInterval = 2) {
        self.window = window; self.imageCache = imageCache; self.delay = max(0, delay)
        let center = NotificationCenter.default
        for name in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in Task { @MainActor [weak self] in self?.refresh() } }
            observers.items.append((center, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in Task { @MainActor [weak self] in self?.refresh() } }
            observers.items.append((workspace, token))
        }
        refresh()
    }
    public func attach(window: NSWindow) { self.window = window; refresh() }
    public func refresh() {
        guard let window else { updateVisibility(isMinimized: false, isOccluded: false, foregroundAppIsFullscreen: false, isAppActive: true); return }
        updateVisibility(isMinimized: window.isMiniaturized, isOccluded: !window.occlusionState.contains(.visible),
            foregroundAppIsFullscreen: Self.frontmostApplicationIsFullscreen(), isAppActive: NSApp?.isActive ?? false)
    }
    /// 可注入可见性事件进行确定性测试；激活恢复路径不经过任何延迟。
    public func updateVisibility(isMinimized: Bool, isOccluded: Bool, foregroundAppIsFullscreen: Bool, isAppActive: Bool) {
        let low = isMinimized || isOccluded || (!isAppActive && foregroundAppIsFullscreen)
        wantsLowPower = low
        if !low {
            pending?.cancel(); pending = nil; setActive(false); return
        }
        guard !isLowPowerActive, pending == nil else { return }
        let seconds = delay
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, !Task.isCancelled, self.wantsLowPower else { return }
            self.pending = nil; self.setActive(true)
        }
    }
    public func stop() { pending?.cancel(); pending = nil; observers.clear(); setActive(false) }
    private func setActive(_ active: Bool) {
        guard active != isLowPowerActive else { return }
        isLowPowerActive = active; if active { imageCache?.trimMemory() }; onChange?(active)
    }
    private static func frontmostApplicationIsFullscreen() -> Bool {
        guard let application = NSWorkspace.shared.frontmostApplication,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        // 仅读取窗口几何信息，不读取标题或画面，不需要屏幕录制权限。
        for info in windows {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == application.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            for screen in NSScreen.screens {
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
                let display = CGDisplayBounds(number.uint32Value)
                if abs(rect.minX - display.minX) <= 2 && abs(rect.minY - display.minY) <= 2 && rect.width >= display.width - 2 && rect.height >= display.height - 2 { return true }
            }
        }
        return false
    }
    deinit { pending?.cancel() }
}

private final class LowPowerObservationLifetime: @unchecked Sendable {
    var items: [(NotificationCenter, NSObjectProtocol)] = []
    func clear() { for (center, token) in items { center.removeObserver(token) }; items.removeAll() }
    deinit { clear() }
}
