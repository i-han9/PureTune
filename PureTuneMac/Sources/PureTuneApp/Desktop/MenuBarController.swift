import AppKit
import Combine
import PureTuneCore

/// 原生菜单按打开时的最新状态构建，穿透锁定后仍能通过菜单栏解锁。
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let vm: PlayerViewModel
    private(set) var statusItem: NSStatusItem?
    private var subscriptions = Set<AnyCancellable>()
    var showsTrackTitle: Bool { didSet { refresh() } }
    private var stopped = false

    init(vm: PlayerViewModel, showsTrackTitle: Bool = true) {
        self.vm = vm
        self.showsTrackTitle = showsTrackTitle
        super.init()
        vm.$settings.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        vm.$currentTrack.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        vm.$isPlaying.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        refresh()
    }

    func refresh() {
        guard !stopped else { return }
        guard vm.settings.showMenuBarControl else {
            removeStatusItem()
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            let menu = NSMenu(title: "PureTune")
            menu.autoenablesItems = false
            menu.delegate = self
            item.menu = menu
            statusItem = item
        }
        guard let button = statusItem?.button else { return }
        let image = NSImage(systemSymbolName: vm.isPlaying ? "waveform" : "music.note", accessibilityDescription: "PureTune 音乐控制")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        if showsTrackTitle, let track = vm.currentTrack {
            button.title = " " + String(track.name.prefix(16)) + (track.name.count > 16 ? "…" : "")
        } else {
            button.title = ""
        }
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.toolTip = vm.currentTrack.map { "\($0.name) — \($0.artists)" } ?? "PureTune"
        button.setAccessibilityLabel(button.toolTip ?? "PureTune 音乐控制")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = NSMenuItem(title: vm.currentTrack?.name ?? "PureTune · 尚未播放", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        if let track = vm.currentTrack {
            let artist = NSMenuItem(title: track.artists.isEmpty ? "未知歌手" : track.artists, action: nil, keyEquivalent: "")
            artist.isEnabled = false
            menu.addItem(artist)
        }
        menu.addItem(.separator())
        add(vm.isPlaying ? "暂停" : "播放", command: .playPause, to: menu, enabled: vm.currentTrack != nil)
        add("上一首", command: .previous, to: menu, enabled: !vm.queue.isEmpty)
        add("下一首", command: .next, to: menu, enabled: !vm.queue.isEmpty)
        add(vm.currentTrack?.isLiked == true ? "取消喜欢" : "喜欢", command: .like, to: menu, enabled: vm.currentTrack != nil)
        menu.addItem(.separator())
        let lyrics = add(vm.isDesktopLyricsOpen ? "关闭桌面悬浮歌词" : "开启桌面悬浮歌词", command: .lyrics, to: menu, key: "l")
        lyrics.state = vm.isDesktopLyricsOpen ? .on : .off
        let clickThrough = add(vm.settings.desktopLyricsClickThrough ? "解除桌面歌词鼠标穿透" : "开启桌面歌词鼠标穿透", command: .clickThrough, to: menu, key: "l")
        clickThrough.keyEquivalentModifierMask = [.command, .shift]
        clickThrough.state = vm.settings.desktopLyricsClickThrough ? .on : .off
        let source = NSMenuItem(title: "切换音源", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "切换音源")
        submenu.autoenablesItems = false
        add("网易云音乐", command: .netease, to: submenu).state = vm.activeSource == .netease ? .on : .off
        add("QQ 音乐", command: .qq, to: submenu).state = vm.activeSource == .qq ? .on : .off
        source.submenu = submenu
        menu.addItem(source)
        menu.addItem(.separator())
        add("显示主窗口", command: .showWindow, to: menu)
        add("偏好设置…", command: .settings, to: menu, key: ",")
        menu.addItem(.separator())
        add("退出 PureTune", command: .quit, to: menu, key: "q")
    }

    func stop() {
        stopped = true
        subscriptions.removeAll()
        removeStatusItem()
    }

    private func removeStatusItem() {
        if let statusItem {
            statusItem.menu?.delegate = nil
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    private enum Command: Int {
        case playPause, previous, next, like, lyrics, clickThrough, netease, qq, showWindow, settings, quit
    }

    @discardableResult
    private func add(_ title: String, command: Command, to menu: NSMenu, enabled: Bool = true, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(performCommand(_:)), keyEquivalent: key)
        item.target = self
        item.tag = command.rawValue
        item.isEnabled = enabled
        item.keyEquivalentModifierMask = key.isEmpty ? [] : [.command]
        menu.addItem(item)
        return item
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        guard let command = Command(rawValue: sender.tag) else { return }
        switch command {
        case .playPause: vm.togglePlayPause()
        case .previous: vm.playPrevious()
        case .next: vm.playNext()
        case .like: vm.toggleLike()
        case .lyrics: vm.toggleDesktopLyrics()
        case .clickThrough: vm.toggleDesktopLyricsClickThrough()
        case .netease: vm.switchSource(.netease)
        case .qq:
            vm.switchSource(.qq)
            if vm.isLoginModalOpen { restorePureTuneMainWindow(vm) }
        case .showWindow: restorePureTuneMainWindow(vm)
        case .settings:
            restorePureTuneMainWindow(vm)
            vm.isSettingsOpen = true
        case .quit: NSApp.terminate(nil)
        }
    }

    deinit {
        if let item = statusItem {
            Task { @MainActor in NSStatusBar.system.removeStatusItem(item) }
        }
    }
}
