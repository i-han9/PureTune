import AppKit
import SwiftUI
import PureTuneCore

struct DesktopLyricsView: View {
    @ObservedObject var vm: PlayerViewModel
    @ObservedObject var interaction: DesktopLyricsInteraction
    let switchStyle: () -> Void
    let lock: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var immersive: Bool { vm.settings.desktopLyricsStyle != "Classic" }
    private var controlsVisible: Bool { interaction.hovered && !interaction.clickThrough }
    private var fontSize: Double {
        let value = immersive ? vm.settings.desktopLyricsImmersiveFontSize : vm.settings.desktopLyricsFontSize
        return value.isFinite ? min(48, max(14, value)) : (immersive ? 22 : 26)
    }
    private var opacity: Double {
        let value = vm.settings.desktopLyricsOpacity
        return value.isFinite ? min(1, max(0.2, value)) : 0.92
    }

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 18)
                .fill(reduceTransparency ? AnyShapeStyle(Color.hex(0x14151A)) : AnyShapeStyle(.ultraThinMaterial))
                .overlay(RoundedRectangle(cornerRadius: 18).fill(Color.hex(0x14151A, alpha: 200.0 / 255.0)))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.10)))
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(false)
            Group {
                if immersive {
                    LyricScrollView(vm: vm, fontSize: fontSize, outlined: true, allowsBlur: false,
                                    interactionEnabled: !interaction.clickThrough)
                } else {
                    classicLyrics
                }
            }
            .opacity(opacity)
            .padding(.top, 64).padding(.bottom, 10)
            .allowsHitTesting(!interaction.clickThrough)
            controls
                .padding(10)
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .accessibilityHidden(!controlsVisible)
        }
        .background(DesktopPanelSurface(interaction: interaction))
        .foregroundStyle(.white).tint(.white)
        .preferredColorScheme(.dark)
        .animation(interaction.clickThrough ? nil : .easeOut(duration: 0.16), value: controlsVisible)
        .onChange(of: interaction.clickThrough) { _, enabled in
            if enabled { interaction.hovered = false }
        }
    }

    private var classicLyrics: some View {
        VStack(spacing: 7) {
            if vm.lyrics.indices.contains(vm.activeLyricIndex) {
                let line = vm.lyrics[vm.activeLyricIndex]
                Text(line.text.isEmpty ? "♪" : line.text)
                    .font(.system(size: fontSize, weight: .bold))
                if vm.settings.showLyricsTranslation && line.hasTranslation {
                    Text(line.translation).font(.system(size: fontSize * 0.62, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            } else {
                Text(vm.currentTrack?.name ?? "PureTune · 让音乐开始")
                    .font(.system(size: fontSize, weight: .bold))
                if vm.currentTrack != nil {
                    Text(vm.lyrics.isEmpty ? "纯音乐，请欣赏" : "♪")
                        .font(.system(size: fontSize * 0.62, weight: .semibold))
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.5)
        .modifier(LyricOutline())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 18)
        // 单行歌词区域同时作为拖动区域，不绑定跳转手势。
        .allowsHitTesting(false)
    }

    private var controls: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                symbol("backward.end.fill", help: "上一首") { vm.playPrevious() }
                symbol(vm.isPlaying ? "pause.fill" : "play.fill", help: vm.isPlaying ? "暂停" : "播放") { vm.togglePlayPause() }
                symbol("forward.end.fill", help: "下一首") { vm.playNext() }
                Divider().frame(height: 14)
                Button(immersive ? "歌词页" : "单行", action: switchStyle)
                    .help("切换为\(immersive ? "传统单行" : "多行歌词页")")
                if vm.hasLyricsTranslation {
                    Button("译") { vm.toggleTranslation() }
                        .foregroundStyle(.white.opacity(vm.settings.showLyricsTranslation ? 1 : 0.45))
                        .help("显示或隐藏译文")
                }
                Spacer(minLength: 0)
                symbol("arrow.up.left.and.arrow.down.right", help: "返回主界面") {
                    restorePureTuneMainWindow(vm)
                }
                symbol("xmark", help: "关闭桌面歌词") { vm.toggleDesktopLyrics() }
            }
            HStack(spacing: 8) {
                Button("A−") { adjustFont(by: -1) }.disabled(fontSize <= 14).help("缩小字号")
                Text("\(Int(fontSize))").monospacedDigit().frame(width: 22)
                Button("A+") { adjustFont(by: 1) }.disabled(fontSize >= 48).help("放大字号")
                Divider().frame(height: 12)
                Image(systemName: "circle.lefthalf.filled").accessibilityHidden(true)
                Slider(value: Binding(get: { opacity }, set: { vm.settings.desktopLyricsOpacity = $0 }),
                       in: 0.2...1, onEditingChanged: { editing in if !editing { vm.persistSettings() } })
                    .frame(minWidth: 50, maxWidth: 180)
                    .accessibilityLabel("歌词透明度")
                Text("\(Int(opacity * 100))%").monospacedDigit().frame(width: 34)
                Spacer(minLength: 0)
                Button(action: lock) { Label("穿透", systemImage: "lock.fill") }
                    .help("开启鼠标穿透；可通过系统菜单栏或 ⌘⇧L 解除")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .buttonStyle(.plain)
        .controlSize(.mini)
    }

    private func symbol(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .help(help).accessibilityLabel(help)
    }

    private func adjustFont(by delta: Double) {
        let next = min(48, max(14, fontSize + delta))
        if immersive { vm.settings.desktopLyricsImmersiveFontSize = next }
        else { vm.settings.desktopLyricsFontSize = next }
        vm.persistSettings()
    }
}

/// 活跃于非激活窗口的原生跟踪区，同时为未被控件占用的空白区域提供窗口拖动。
private struct DesktopPanelSurface: NSViewRepresentable {
    let interaction: DesktopLyricsInteraction
    func makeNSView(context: Context) -> SurfaceView { SurfaceView(interaction: interaction) }
    func updateNSView(_ view: SurfaceView, context: Context) { view.interaction = interaction }

    final class SurfaceView: NSView {
        var interaction: DesktopLyricsInteraction
        private var tracking: NSTrackingArea?
        init(interaction: DesktopLyricsInteraction) {
            self.interaction = interaction
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(next)
            tracking = next
        }
        override func mouseEntered(with event: NSEvent) {
            if !interaction.clickThrough { interaction.hovered = true }
        }
        override func mouseMoved(with event: NSEvent) {
            if !interaction.clickThrough && !interaction.hovered { interaction.hovered = true }
        }
        override func mouseExited(with event: NSEvent) { interaction.hovered = false }
        override func mouseDown(with event: NSEvent) {
            guard !interaction.clickThrough else { return }
            window?.performDrag(with: event)
        }
    }
}
