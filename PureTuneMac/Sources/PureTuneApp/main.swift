import SwiftUI
import AppKit
import PureTuneCore

/// PureTune macOS 根容器视图：在主壳界面与全屏动态取色沉浸歌词页之间丝滑切换
struct PureTuneRootView: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        ZStack {
            MainShellView(vm: vm)
                .opacity(vm.isLyricsOpen ? 0 : 1)
                .allowsHitTesting(!vm.isLyricsOpen)

            if vm.isLyricsOpen {
                ImmersiveLyricsView(vm: vm)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .bottom)),
                        removal: .opacity
                    ))
                    .zIndex(10)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: vm.isLyricsOpen)
        .preferredColorScheme((vm.isLyricsOpen || !vm.theme.isLight) ? .dark : .light)
    }
}

@MainActor
final class PureTuneAppDelegate: NSObject, NSApplicationDelegate {
    let vm = PlayerViewModel()
    var mainWindow: NSWindow?
    var desktopIntegration: DesktopIntegration?
    private var scrollerObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "PureTune"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 960, height: 620)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PureTuneRootView(vm: vm))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.mainWindow = window
        self.installOverlayScrollerGuard(on: window)

        vm.lowPowerMonitor.attach(window: window)
        self.desktopIntegration = DesktopIntegration(vm: vm, mainWindow: window)

        vm.onRestoreMainWindow = { [weak self] in
            self?.restoreMainWindow()
        }

        NSApp.activate(ignoringOtherApps: true)
        Task {
            await vm.bootstrap()
        }

        // 支持自动化验收模式：若传入 --smoke-screenshot <path>，等待在线数据加载渲染稳定后导出实机窗口快照并安全退出
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--smoke-screenshot"), idx + 1 < args.count {
            let outPath = args[idx + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3.2))
                self.captureWindowSnapshot(to: outPath)
                NSApp.terminate(nil)
            }
        }
    }

    func restoreMainWindow() {
        guard let window = mainWindow else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            restoreMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let obs = scrollerObserver {
            NotificationCenter.default.removeObserver(obs)
            scrollerObserver = nil
        }
        desktopIntegration?.stop()
        vm.lowPowerMonitor.stop()
        vm.nowPlaying.invalidate()
        vm.audioEngine.stop()
    }

    /// AppKit 底层防白槽守卫：即便用户接入外接滚轮鼠标触发系统 Legacy Scroller，也强制所有滚动容器使用零底槽 Overlay 模式并隐藏侧栏槽位。
    private func installOverlayScrollerGuard(on window: NSWindow) {
        let enforce: @MainActor @Sendable () -> Void = { [weak window] in
            guard let root = window?.contentView else { return }
            Self.enforceOverlayScrollers(in: root)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: enforce)
        scrollerObserver = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in enforce() }
        }
    }

    private static func enforceOverlayScrollers(in view: NSView) {
        if let scrollView = view as? NSScrollView {
            scrollView.scrollerStyle = .overlay
            scrollView.drawsBackground = false
        }
        for sub in view.subviews {
            enforceOverlayScrollers(in: sub)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 保持 macOS 音乐播放器惯例：关闭窗口时退居菜单栏/Dock 后台继续无缝播歌，Cmd+Q 才彻底退出
        return false
    }

    private func captureWindowSnapshot(to path: String) {
        guard let view = mainWindow?.contentView else { return }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = PureTuneAppDelegate()
    app.delegate = delegate
    app.run()
}
