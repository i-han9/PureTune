import AppKit
import Combine
import SwiftUI
import PureTuneCore

/// 由应用生命周期持有；初始化即订阅状态，销毁前可显式调用 stop()。
@MainActor
final class DesktopLyricsPanelController: NSObject, NSWindowDelegate {
    let panel: NSPanel
    private let vm: PlayerViewModel
    private let interaction = DesktopLyricsInteraction()
    private var subscriptions = Set<AnyCancellable>()
    private var saveTask: Task<Void, Never>?
    private var applyingFrame = false
    private var displayedStyle: String
    private var stopped = false

    init(vm: PlayerViewModel) {
        self.vm = vm
        displayedStyle = vm.settings.desktopLyricsStyle == "Classic" ? "Classic" : "Immersive"
        panel = DesktopLyricsPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                   backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.title = "PureTune 桌面歌词"
        panel.delegate = self
        panel.contentView = DesktopLyricsHostingView(rootView: DesktopLyricsView(vm: vm, interaction: interaction,
            switchStyle: { [weak self] in self?.switchMode() },
            lock: { [weak self] in self?.setClickThrough(true) }))
        restoreFrame()
        vm.$isDesktopLyricsOpen.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.syncFromViewModel()
        }.store(in: &subscriptions)
        vm.$settings.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.syncFromViewModel()
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.fitToScreens() }.store(in: &subscriptions)
        syncFromViewModel()
    }

    /// 原生事件穿透直接作用于窗口，悬停状态同步清空，不留透明的交互遮挡层。
    func setClickThrough(_ enabled: Bool) {
        panel.ignoresMouseEvents = enabled
        panel.isMovableByWindowBackground = !enabled
        interaction.clickThrough = enabled
        interaction.hovered = false
        if vm.settings.desktopLyricsClickThrough != enabled {
            vm.settings.desktopLyricsClickThrough = enabled
            vm.persistSettings()
        }
    }

    func syncFromViewModel() {
        guard !stopped else { return }
        let nextStyle = vm.settings.desktopLyricsStyle == "Classic" ? "Classic" : "Immersive"
        if displayedStyle != nextStyle {
            saveSize(for: displayedStyle)
            displayedStyle = nextStyle
            resizeForStyle()
        }
        if interaction.clickThrough != vm.settings.desktopLyricsClickThrough || panel.ignoresMouseEvents != vm.settings.desktopLyricsClickThrough {
            setClickThrough(vm.settings.desktopLyricsClickThrough)
        }
        if vm.isDesktopLyricsOpen {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else {
            interaction.hovered = false
            panel.orderOut(nil)
        }
    }

    func switchMode() {
        saveSize(for: displayedStyle)
        vm.settings.desktopLyricsStyle = displayedStyle == "Classic" ? "Immersive" : "Classic"
        syncFromViewModel()
        vm.persistSettings()
    }

    func stop() {
        guard !stopped else { return }
        persistFrame()
        stopped = true
        saveTask?.cancel()
        subscriptions.removeAll()
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func windowDidMove(_ notification: Notification) { scheduleFrameSave() }
    func windowDidResize(_ notification: Notification) { scheduleFrameSave() }
    func windowDidEndLiveResize(_ notification: Notification) { persistFrame() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if vm.isDesktopLyricsOpen { vm.toggleDesktopLyrics() }
        return false
    }

    private func requestedSize() -> NSSize {
        let s = vm.settings
        let classic = displayedStyle == "Classic"
        let width = classic ? s.desktopLyricsWidth : s.desktopLyricsImmersiveWidth
        let height = classic ? s.desktopLyricsHeight : s.desktopLyricsImmersiveHeight
        return NSSize(width: width.isFinite ? max(classic ? 620 : 420, min(2000, width)) : (classic ? 740 : 460),
                      height: height.isFinite ? max(classic ? 152 : 260, min(1400, height)) : (classic ? 152 : 360))
    }

    private func updateMinimumSize() {
        panel.minSize = displayedStyle == "Classic" ? NSSize(width: 620, height: 152) : NSSize(width: 420, height: 260)
    }

    private func restoreFrame() {
        updateMinimumSize()
        let size = requestedSize()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 60)
        // 坐标使用 AppKit 屏幕坐标系；沿用共享设置字段保存，支持负坐标副屏。
        if let left = vm.settings.desktopLyricsLeft, let top = vm.settings.desktopLyricsTop, left.isFinite, top.isFinite {
            origin = NSPoint(x: left, y: top)
        }
        applyingFrame = true
        panel.setFrame(visibleFrame(NSRect(origin: origin, size: size)), display: false)
        applyingFrame = false
    }

    private func resizeForStyle() {
        saveTask?.cancel()
        let old = panel.frame
        let size = requestedSize()
        applyingFrame = true
        updateMinimumSize()
        let frame = NSRect(x: old.midX - size.width / 2, y: old.midY - size.height / 2, width: size.width, height: size.height)
        panel.setFrame(visibleFrame(frame), display: true,
                       animate: panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        applyingFrame = false
        persistFrame()
    }

    private func fitToScreens() {
        applyingFrame = true
        panel.setFrame(visibleFrame(panel.frame), display: panel.isVisible)
        applyingFrame = false
        persistFrame()
    }

    private func visibleFrame(_ frame: NSRect) -> NSRect {
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let screen = screens.max(by: { intersectionArea($0, frame) < intersectionArea($1, frame) }) else { return frame }
        let target = intersectionArea(screen, frame) > 0 ? screen : (NSScreen.main?.visibleFrame ?? screen)
        let width = min(frame.width, target.width)
        let height = min(frame.height, target.height)
        return NSRect(x: min(max(frame.minX, target.minX), target.maxX - width),
                      y: min(max(frame.minY, target.minY), target.maxY - height), width: width, height: height)
    }

    private func intersectionArea(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    private func saveSize(for style: String) {
        if style == "Classic" {
            vm.settings.desktopLyricsWidth = panel.frame.width
            vm.settings.desktopLyricsHeight = panel.frame.height
        } else {
            vm.settings.desktopLyricsImmersiveWidth = panel.frame.width
            vm.settings.desktopLyricsImmersiveHeight = panel.frame.height
        }
    }

    private func scheduleFrameSave() {
        guard !applyingFrame && !stopped else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.persistFrame()
        }
    }

    private func persistFrame() {
        guard !applyingFrame && !stopped else { return }
        saveSize(for: displayedStyle)
        vm.settings.desktopLyricsLeft = panel.frame.minX
        vm.settings.desktopLyricsTop = panel.frame.minY
        vm.persistSettings()
    }

    deinit {
        saveTask?.cancel()
        let window = panel
        Task { @MainActor in
            window.delegate = nil
            window.orderOut(nil)
            window.contentView = nil
        }
    }
}

/// 拒绝成为键盘窗口，点击播控或拖拽歌词不会夺走前台应用焦点。
private final class DesktopLyricsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 非激活窗口中的控件在第一次点击时即可执行，无需先激活应用。
private final class DesktopLyricsHostingView: NSHostingView<DesktopLyricsView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class DesktopLyricsInteraction: ObservableObject {
    @Published var hovered = false
    @Published var clickThrough = false
}
