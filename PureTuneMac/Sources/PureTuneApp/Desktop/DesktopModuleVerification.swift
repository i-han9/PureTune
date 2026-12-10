#if PURETUNE_DESKTOP_VERIFICATION
import AppKit
import SwiftUI
import PureTuneCore

/// 独立验证入口：以 PURETUNE_DESKTOP_VERIFICATION 编译并排除占位 main.swift。
/// 使用隔离的临时设置目录，不读取真实账号，不请求远程音源。
// 在 PureTuneMac 目录中复现，兼容原生与新版 Xcode 构建后端：
//
// swift build
// python3 - <<'PY'
// import pathlib, platform, subprocess
// output = pathlib.Path(subprocess.check_output(['swift', 'build', '--show-bin-path'], text=True).strip())
// sources = sorted(str(p) for p in pathlib.Path('Sources/PureTuneApp').rglob('*.swift') if p.name != 'main.swift')
// native = output / 'PureTuneCore.build'
// modules = output / 'Modules' if native.exists() else output
// objects = sorted(str(p) for p in native.glob('*.swift.o')) if native.exists() else sorted(str(p) for p in pathlib.Path('.build').glob('**/Debug/PureTuneCore-t.build/Objects-normal/' + platform.machine() + '/*.o'))
// assert objects
// executable = output / 'DesktopVerification'
// subprocess.run(['swiftc', '-parse-as-library', '-D', 'PURETUNE_DESKTOP_VERIFICATION', '-I', str(modules), *sources, *objects, '-o', str(executable)], check=True)
// subprocess.run([str(executable)], check=True)
// PY
//
// 快照输出至构建产物目录。真实全屏应用上方显示、物理鼠标拖拽及能耗需在目标机器补充人工验收。
struct DesktopModuleVerification {
    @MainActor
    static func main() async {
        setbuf(stdout, nil)
        do { try await run() }
        catch {
            print("验证失败：\(error)")
            exit(1)
        }
    }

    @MainActor
    private static func run() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PureTune-DesktopVerification-\(UUID().uuidString)")
        let paths = AppPaths(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let vm = PlayerViewModel(paths: paths)
        vm.settings.showMenuBarControl = false
        vm.settings.enableAmbientMotion = false
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1100, height: 760),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let desktop = DesktopIntegration(vm: vm, mainWindow: window)
        defer { desktop.stop() }
        let panel = desktop.lyrics.panel
        try check(!panel.canBecomeKey && !panel.canBecomeMain, "悬浮窗拒绝键盘焦点")
        try check(panel.contentView?.acceptsFirstMouse(for: nil) == true, "非激活面板首击可操作")
        try check(panel.styleMask.contains([.borderless, .nonactivatingPanel, .resizable]), "原生非激活可缩放面板")
        try check(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]), "虚拟桌面及全屏辅助窗口配置")
        try check(panel.level == .statusBar && !panel.isOpaque && !panel.hasShadow, "透明置顶窗口配置")
        try check(!panel.isReleasedWhenClosed, "面板关闭后由控制器保有")
        try check(panel.frame.size == NSSize(width: 460, height: 360), "默认多行尺寸")

        desktop.lyrics.setClickThrough(true)
        try check(panel.ignoresMouseEvents && vm.settings.desktopLyricsClickThrough, "原生事件穿透与共享状态同步")
        try check(vm.settingsService.load().desktopLyricsClickThrough, "穿透设置持久化")
        let menu = NSMenu()
        desktop.menuBar.menuNeedsUpdate(menu)
        guard let unlock = menu.items.first(where: { $0.title == "解除桌面歌词鼠标穿透" }), let action = unlock.action else {
            throw Failure(message: "菜单缺少穿透解锁入口")
        }
        app.sendAction(action, to: unlock.target, from: unlock)
        desktop.lyrics.syncFromViewModel()
        try check(!panel.ignoresMouseEvents && !vm.settings.desktopLyricsClickThrough, "菜单栏原生动作解除穿透")

        panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY, width: 490, height: 390), display: false)
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        desktop.lyrics.switchMode()
        try check(panel.frame.size == NSSize(width: 740, height: 152), "单行默认尺寸")
        try check(abs(panel.frame.midX - center.x) < 1 && abs(panel.frame.midY - center.y) < 1, "模式切换以中心点为锚点")
        panel.setContentSize(NSSize(width: 780, height: 180))
        vm.settings.desktopLyricsFontSize = 31
        vm.settings.desktopLyricsImmersiveFontSize = 23
        desktop.lyrics.switchMode()
        try check(panel.frame.size == NSSize(width: 490, height: 390), "多行尺寸独立恢复")
        desktop.lyrics.switchMode()
        try check(panel.frame.size == NSSize(width: 780, height: 180), "单行尺寸独立恢复")
        let saved = vm.settingsService.load()
        try check(saved.desktopLyricsFontSize == 31 && saved.desktopLyricsImmersiveFontSize == 23, "两种模式独立字号持久化")

        vm.settings.showMenuBarControl = true
        desktop.menuBar.refresh()
        try check(desktop.menuBar.statusItem != nil, "动态创建菜单栏入口")
        vm.settings.showMenuBarControl = false
        desktop.menuBar.refresh()
        try check(desktop.menuBar.statusItem == nil, "动态移除菜单栏入口")

        vm.volume = 0.95
        try check(desktop.keyboard.handle(key(126, window: window)), "上方向键被消费")
        try check(abs(vm.volume - 1) < 0.001, "音量步进与上限")
        _ = desktop.keyboard.handle(key(125, window: window))
        try check(abs(vm.volume - 0.95) < 0.001, "下方向键降低音量百分之五")
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        window.contentView = editor
        window.makeFirstResponder(editor)
        try check(!desktop.keyboard.handle(key(125, window: window)), "文本输入保留原生方向键")
        try check(!desktop.keyboard.handle(key(49, window: window, characters: " ")), "文本输入保留空格")
        desktop.lyrics.setClickThrough(true)
        try check(desktop.keyboard.handle(key(37, window: window, flags: [.command, .shift], characters: "L")), "文本编辑时仍可解除穿透")
        desktop.lyrics.syncFromViewModel()
        try check(!panel.ignoresMouseEvents, "文本编辑时快捷键解除原生窗口穿透")
        window.makeFirstResponder(nil)
        window.contentView = NSView()
        _ = desktop.keyboard.handle(key(37, window: window, flags: [.command, .shift], characters: "L"))
        try check(vm.settings.desktopLyricsClickThrough, "命令加上档加 L 切换穿透")
        _ = desktop.keyboard.handle(key(43, window: window, flags: .command, characters: ","))
        try check(vm.isSettingsOpen, "命令加逗号打开偏好设置")
        vm.isCoverFocusMode = true
        vm.isLyricsOpen = true
        vm.isQueueOpen = true
        _ = desktop.keyboard.dismissTopmostLayer()
        try check(!vm.isSettingsOpen && vm.isCoverFocusMode, "退出键先关闭设置浮层")
        _ = desktop.keyboard.dismissTopmostLayer()
        try check(!vm.isCoverFocusMode && vm.isLyricsOpen, "退出键先退出纯享模式")
        _ = desktop.keyboard.dismissTopmostLayer()
        try check(!vm.isLyricsOpen && vm.isQueueOpen, "退出键随后收起歌词页")
        _ = desktop.keyboard.dismissTopmostLayer()
        try check(!vm.isQueueOpen, "退出键最后收起队列")

        // 使用本地生成的封面与双语歌词检查真实 SwiftUI 布局和绘制。
        vm.currentTrack = TrackItem(id: 1, name: "夜航 · 测试曲目", artists: "PureTune", album: "沉浸声场")
        vm.currentCoverImage = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            NSGradient(starting: NSColor.systemIndigo, ending: NSColor.systemPink)?.draw(in: rect, angle: 35)
            return true
        }
        if let image = vm.currentCoverImage { vm.coverPalette = ColorExtractor.extract(image) }
        vm.duration = 244
        vm.position = 19
        vm.lyrics = (0..<12).map { LyricLine(time: Double($0 * 8), text: "第 \($0 + 1) 句 · 沿着星光继续远行", translation: "Follow the starlight, carry on") }
        vm.activeLyricIndex = 2
        vm.isLyricsOpen = true
        let host = NSHostingView(rootView: ImmersiveLyricsView(vm: vm))
        window.contentView = host
        window.setContentSize(NSSize(width: 1100, height: 760))
        window.makeFirstResponder(host)
        try check(desktop.keyboard.handle(key(125, window: window)), "SwiftUI 宿主焦点响应快捷键")
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let output = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        try snapshot(host, to: output.appendingPathComponent("job2b-immersive.png"))
        vm.isCoverFocusMode = true
        try await Task.sleep(for: .milliseconds(650))
        host.layoutSubtreeIfNeeded()
        try snapshot(host, to: output.appendingPathComponent("job2b-cover-focus.png"))
        vm.isDesktopLyricsOpen = true
        try await Task.sleep(for: .milliseconds(100))
        try check(panel.isVisible, "桌面歌词状态显示原生窗口")
        desktop.lyrics.setClickThrough(false)
        if let desktopHost = panel.contentView as? NSHostingView<DesktopLyricsView> {
            desktopHost.rootView.interaction.hovered = true
            try await Task.sleep(for: .milliseconds(200))
            desktopHost.layoutSubtreeIfNeeded()
            try snapshot(desktopHost, to: output.appendingPathComponent("job2b-desktop-classic.png"))
            desktop.lyrics.switchMode()
            try await Task.sleep(for: .milliseconds(300))
            desktopHost.layoutSubtreeIfNeeded()
            try snapshot(desktopHost, to: output.appendingPathComponent("job2b-desktop-immersive.png"))
            desktop.lyrics.setClickThrough(true)
            try check(!desktopHost.rootView.interaction.hovered && desktopHost.rootView.interaction.clickThrough,
                      "穿透立即清空悬停背板与控制栏")
        } else {
            throw Failure(message: "桌面歌词未嵌入原生宿主视图")
        }
        vm.isDesktopLyricsOpen = false
        try await Task.sleep(for: .milliseconds(100))
        try check(!panel.isVisible, "关闭歌词隐藏原生窗口")
        for _ in 0..<3 {
            vm.isDesktopLyricsOpen = true
            desktop.lyrics.syncFromViewModel()
            // borderless 面板没有标准关闭按钮；分别验证委托路径与直接 close 的所有权。
            try check(!desktop.lyrics.windowShouldClose(panel), "关闭委托使用隐藏而非释放")
            desktop.lyrics.syncFromViewModel()
            try check(!vm.isDesktopLyricsOpen && !panel.isVisible, "关闭委托同步隐藏面板")
            panel.close()
        }
        vm.isDesktopLyricsOpen = true
        desktop.lyrics.syncFromViewModel()
        try check(panel.isVisible && panel.contentView != nil, "重复关闭后可安全重开")
        desktop.stop()
        try check(desktop.menuBar.statusItem == nil && panel.contentView == nil, "停止模块释放菜单栏及窗口内容")
        print("Job 2B 原生验证全部通过；渲染快照：\(output.path)")
    }

    struct Failure: Error { let message: String }

    @MainActor
    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(message: message) }
        print("通过：\(message)")
    }

    @MainActor
    private static func key(_ code: UInt16, window: NSWindow, flags: NSEvent.ModifierFlags = [], characters: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    @MainActor
    private static func snapshot(_ view: NSView, to url: URL) throws {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure(message: "无法创建绘图缓存") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failure(message: "无法编码快照") }
        try data.write(to: url)
        print("快照：\(url.path)")
    }
}

/// 使用独立的 C 入口，避免包管理器将条件编译内的测试入口误判为正式应用入口。
@MainActor
@_cdecl("main")
func runDesktopVerification(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    let app = NSApplication.shared
    Task { @MainActor in
        await DesktopModuleVerification.main()
        exit(0)
    }
    app.run()
    return 0
}
#endif
