import AppKit

/// 在应用代理或主窗口协调器中持有一个实例即可装配三个桌面模块。
/// 示例：desktop = DesktopIntegration(vm: vm, mainWindow: window)
/// 终止应用前调用 stop()；此入口不依赖沉浸页是否正在显示。
@MainActor
final class DesktopIntegration {
    let lyrics: DesktopLyricsPanelController
    let menuBar: MenuBarController
    let keyboard: KeyboardShortcutsController

    init(vm: PlayerViewModel, mainWindow: NSWindow? = nil) {
        lyrics = DesktopLyricsPanelController(vm: vm)
        menuBar = MenuBarController(vm: vm)
        keyboard = KeyboardShortcutsController(vm: vm, mainWindow: mainWindow)
    }

    func stop() {
        keyboard.stop()
        menuBar.stop()
        lyrics.stop()
    }
}

/// 优先调用 Shell 提供的恢复入口，独立运行时回退到现有主窗口。
@MainActor
func restorePureTuneMainWindow(_ vm: PlayerViewModel) {
    if let restore = vm.onRestoreMainWindow {
        restore()
    } else if let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain }) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }
    NSApp.activate(ignoringOtherApps: true)
}
