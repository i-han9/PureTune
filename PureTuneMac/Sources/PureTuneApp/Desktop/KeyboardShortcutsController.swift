import AppKit
import SwiftUI

extension Notification.Name {
    static let pureTuneDismissTransientUI = Notification.Name("PureTune.dismissTransientUI")
}

/// 同步返回临时浮层是否消费了退出键，避免一次按键同时关闭多个层级。
@MainActor
final class PureTuneEscapeRequest {
    let vm: PlayerViewModel
    var handled = false
    init(vm: PlayerViewModel) { self.vm = vm }
}

/// 仅安装应用内事件监听，不需要辅助功能权限，也不会截取其他应用的按键。
@MainActor
final class KeyboardShortcutsController {
    private let vm: PlayerViewModel
    weak var mainWindow: NSWindow?
    private var monitor: Any?

    init(vm: PlayerViewModel, mainWindow: NSWindow? = nil) {
        self.vm = vm
        self.mainWindow = mainWindow
        start()
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// 返回是否已消费事件，保留文本编辑、系统组合键和原生弹窗的默认响应链。
    @discardableResult
    func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let window = event.window ?? NSApp.keyWindow,
              !(window is NSPanel), window.canBecomeMain,
              mainWindow == nil || window === mainWindow else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let character = event.charactersIgnoringModifiers?.lowercased()

        // 主窗口的穿透解除命令优先于文本编辑与 sheet 过滤。
        if character == "l" && flags == [.command, .shift] {
            if !event.isARepeat { vm.toggleDesktopLyricsClickThrough() }
            return true
        }
        guard window.attachedSheet == nil, !isTextInput(window.firstResponder) else { return false }

        if flags == .command && character == "," {
            if !event.isARepeat { vm.isSettingsOpen = true }
            return true
        }
        if character == "l" && flags == .command {
            if !event.isARepeat { vm.toggleDesktopLyrics() }
            return true
        }
        if event.keyCode == 53 && flags.isEmpty { return dismissTopmostLayer() }
        guard !vm.isSettingsOpen && !vm.isLoginModalOpen && !vm.isArtistBioOpen else { return false }
        switch event.keyCode {
        case 49 where flags.isEmpty:
            if !event.isARepeat { vm.togglePlayPause() }
        case 123 where flags.isEmpty || flags == .command:
            if !event.isARepeat { vm.playPrevious() }
        case 124 where flags.isEmpty || flags == .command:
            if !event.isARepeat { vm.playNext() }
        case 126 where flags.isEmpty: vm.volume = min(1, vm.volume + 0.05)
        case 125 where flags.isEmpty: vm.volume = max(0, vm.volume - 0.05)
        default: return false
        }
        return true
    }

    @discardableResult
    func dismissTopmostLayer() -> Bool {
        let request = PureTuneEscapeRequest(vm: vm)
        NotificationCenter.default.post(name: .pureTuneDismissTransientUI, object: request)
        if request.handled { return true }
        if vm.isLoginModalOpen { vm.closeLoginModal(); return true }
        if vm.isSettingsOpen { vm.isSettingsOpen = false; return true }
        if vm.isArtistBioOpen { vm.isArtistBioOpen = false; return true }
        if vm.isSearchSuggestVisible { vm.isSearchSuggestVisible = false; return true }
        if vm.isCoverFocusMode {
            withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.46, dampingFraction: 0.88)) {
                vm.isCoverFocusMode = false
            }
            return true
        }
        if vm.isLyricsOpen { vm.isLyricsOpen = false; return true }
        if vm.isQueueOpen { vm.isQueueOpen = false; return true }
        return false
    }

    private func isTextInput(_ responder: NSResponder?) -> Bool {
        if responder is NSTextInputClient { return true }
        var view = responder as? NSView
        while let current = view {
            if current is NSTextView || current is NSTextField || current is NSComboBox { return true }
            view = current.superview
        }
        return false
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
