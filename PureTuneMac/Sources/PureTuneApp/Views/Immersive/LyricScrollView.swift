import AppKit
import SwiftUI
import PureTuneCore

/// Apple Music 风格逐句灵动微柔景深滚动视图（主沉浸歌词页与桌面多行悬浮歌词共用）
struct LyricScrollView: View {
    @ObservedObject var vm: PlayerViewModel
    var fontSize: Double? = nil
    var outlined = false
    var allowsBlur = true
    var interactionEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var browsing = false
    @State private var resumeTask: Task<Void, Never>?

    private var effectiveFontSize: Double {
        if let fontSize, fontSize.isFinite {
            return min(48, max(14, fontSize))
        }
        let s = vm.settings.immersiveLyricsFontSize
        return s.isFinite ? min(42, max(18, s)) : 29.0
    }

    /// 前奏尚未进入首句且首句在 2.4 秒之后时展示 Apple Music 呼吸三圆点
    private var showIntroInterludeDots: Bool {
        guard !outlined, vm.activeLyricIndex < 0, let first = vm.lyrics.first else { return false }
        return first.time > 2.4 && vm.isPlaying
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: outlined ? 10 : 8) {
                        if showIntroInterludeDots {
                            AppleMusicInterludeDots()
                                .padding(.horizontal, 14)
                                .padding(.bottom, 6)
                                .id(-1)
                                .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
                        }

                        ForEach(Array(vm.lyrics.enumerated()), id: \.offset) { index, line in
                            let rawDist = index - vm.activeLyricIndex
                            LyricSentenceView(
                                line: line,
                                signedDistance: rawDist,
                                distance: vm.activeLyricIndex < 0 ? (index + 1) : abs(rawDist),
                                active: index == vm.activeLyricIndex,
                                fontSize: effectiveFontSize,
                                translated: vm.settings.showLyricsTranslation,
                                blurred: allowsBlur && vm.settings.enableLyricBlur && !vm.isLowPowerMode,
                                outlined: outlined,
                                interactive: interactionEnabled,
                                reduceMotion: reduceMotion || vm.isLowPowerMode
                            ) {
                                browsing = false
                                resumeTask?.cancel()
                                vm.seekToLyricLine(line)
                            }
                            .id(index)
                        }
                    }
                    // 首尾留出视觉呼吸垫片，确保第一句和最后一句也能精准停驻在 42% 黄金焦点
                    .padding(.top, geometry.size.height * 0.42)
                    .padding(.bottom, geometry.size.height * 0.54)
                    .padding(.horizontal, outlined ? 12 : 20)
                }
                .background(LyricScrollInteractionProbe {
                    guard interactionEnabled else { return }
                    browsing = true
                    resumeTask?.cancel()
                    resumeTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(3.5))
                        guard !Task.isCancelled else { return }
                        browsing = false
                        center(proxy)
                    }
                })
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.10),
                            .init(color: .black, location: 0.88),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    if vm.lyrics.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "waveform")
                                .font(.system(size: 28, weight: .light))
                            Text(vm.currentTrack == nil ? "让音乐开始" : "纯音乐，请欣赏")
                                .font(.system(size: 17, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.68))
                    }
                }
                .onAppear { center(proxy, animated: false) }
                .onChange(of: vm.activeLyricIndex) { _, _ in if !browsing { center(proxy) } }
                .onChange(of: vm.lyrics) { _, _ in if !browsing { center(proxy, animated: false) } }
                .onChange(of: vm.currentTrack?.identity) { _, _ in
                    resumeTask?.cancel()
                    browsing = false
                    center(proxy, animated: false)
                }
                .onChange(of: effectiveFontSize) { _, _ in if !browsing { center(proxy) } }
                .onDisappear { resumeTask?.cancel() }
            }
        }
    }

    private func center(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard !vm.lyrics.isEmpty else { return }
        let targetID: Int
        if vm.activeLyricIndex < 0 {
            targetID = showIntroInterludeDots ? -1 : 0
        } else {
            targetID = min(vm.lyrics.count - 1, max(0, vm.activeLyricIndex))
        }
        // Apple Music 标志性 42% 偏上黄金视觉锚点，配临界阻尼弹簧滚动
        let anchor = UnitPoint(x: 0.5, y: outlined ? 0.46 : 0.42)
        if animated && !reduceMotion && !vm.isLowPowerMode {
            withAnimation(.spring(response: 0.48, dampingFraction: 0.87)) {
                proxy.scrollTo(targetID, anchor: anchor)
            }
        } else {
            proxy.scrollTo(targetID, anchor: anchor)
        }
    }
}

/// Apple Music 前奏/间奏三圆点呼吸指示器
private struct AppleMusicInterludeDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate * 2.6
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = (sin(t - Double(i) * 0.65) + 1.0) * 0.5
                    Circle()
                        .fill(.white.opacity(0.35 + wave * 0.60))
                        .frame(width: 9, height: 9)
                        .scaleEffect(0.82 + wave * 0.28)
                }
            }
            .padding(.vertical, 8)
        }
        .accessibilityLabel("前奏或间奏中")
    }
}

private struct LyricSentenceView: View {
    let line: LyricLine
    let signedDistance: Int
    let distance: Int
    let active: Bool
    let fontSize: Double
    let translated: Bool
    let blurred: Bool
    let outlined: Bool
    let interactive: Bool
    let reduceMotion: Bool
    let seek: () -> Void
    @State private var hovered = false

    private var highlighted: Bool { hovered && interactive }

    /// 区分已唱（上方略收敛）与待唱（下方更通透）的细腻 Apple Music 明度阶梯
    private var opacity: Double {
        if active { return 1.0 }
        if highlighted { return 0.96 }
        let pastPenalty = signedDistance < 0 ? 0.05 : 0.0
        switch distance {
        case 1: return max(0.22, 0.64 - pastPenalty)
        case 2: return max(0.18, 0.44 - pastPenalty)
        case 3: return max(0.15, 0.29 - pastPenalty * 0.6)
        default: return 0.18
        }
    }

    /// 克制的 Retina 光学微柔景深（最高封顶 1.65pt，彻底杜绝糊成白雾团，句句轮廓清晰可辨）
    private var blur: Double {
        guard blurred && !active && !highlighted else { return 0 }
        switch distance {
        case 1: return 0.35
        case 2: return 0.88
        case 3: return 1.35
        default: return 1.65
        }
    }

    /// 采用 GPU 合成器友好的连续左锚点弹簧缩放营造主次字号差，避免离散字号重排抖动
    private var lineScale: CGFloat {
        if outlined { return active ? 1.0 : 0.90 }
        if active { return 1.0 }
        if highlighted { return 0.91 }
        return 0.84
    }

    private var formattedTimestamp: String {
        let total = max(0, Int(line.time.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var body: some View {
        Button(action: seek) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.text.isEmpty ? "♪" : line.text)
                        .font(.system(size: fontSize, weight: active ? .heavy : .bold))
                        .tracking(active ? -0.45 : -0.25)
                        .foregroundStyle(.white)
                        .shadow(color: .white.opacity(!outlined && active ? 0.22 : 0), radius: 14, y: 1)

                    if translated && line.hasTranslation {
                        Text(line.translation)
                            .font(.system(size: max(13, fontSize * 0.58), weight: active ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(active ? 0.86 : 0.76))
                    }
                }
                .scaleEffect(lineScale, anchor: .leading)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                // 悬停非当前行时，右侧优雅浮现 ▶ mm:ss 直达时间戳胶囊（仅主歌词页展示）
                if !outlined && highlighted && !active {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8, weight: .bold))
                        Text(formattedTimestamp)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.16), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(LyricOutline(enabled: outlined))
            .blur(radius: blur)
            .opacity(opacity)
            .padding(.horizontal, 14)
            .padding(.vertical, outlined ? 7 : 8)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(.white.opacity(highlighted && !active ? 0.08 : 0))
            )
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.86), value: active)
            .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.88), value: distance)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: highlighted)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(interactive)
        .onHover { hovered = $0 }
        .accessibilityLabel(line.text + (translated && line.hasTranslation ? "，" + line.translation : ""))
        .accessibilityHint("跳转至 \(formattedTimestamp) 播放这句歌词")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Apple 字幕级柔和三层光学晕影描边：取代原先 0 半径四向纯黑锯齿硬边，在亮白壁纸上依然圆润清透
struct LyricOutline: ViewModifier {
    var enabled = true
    func body(content: Content) -> some View {
        if enabled {
            content
                .shadow(color: .black.opacity(0.86), radius: 1.35, x: 0, y: 0.4)
                .shadow(color: .black.opacity(0.62), radius: 3.6, x: 0, y: 1.2)
                .shadow(color: .black.opacity(0.36), radius: 7.5, x: 0, y: 2.4)
        } else {
            content
        }
    }
}

/// 只观察真实输入事件；程序化滚动不会被误判为用户浏览。
private struct LyricScrollInteractionProbe: NSViewRepresentable {
    var interaction: () -> Void
    func makeNSView(context: Context) -> ProbeView { ProbeView(interaction: interaction) }
    func updateNSView(_ view: ProbeView, context: Context) { view.interaction = interaction }
    static func dismantleNSView(_ view: ProbeView, coordinator: ()) { view.stop() }

    final class ProbeView: NSView {
        var interaction: () -> Void
        private var monitor: Any?
        init(interaction: @escaping () -> Void) {
            self.interaction = interaction
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                self.interaction()
                return event
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
