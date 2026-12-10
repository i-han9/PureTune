import SwiftUI
import PureTuneCore

struct FloatingPlayerPill: View {
    @ObservedObject var vm: PlayerViewModel

    private var modeSymbol: String {
        switch vm.playMode {
        case .sequential: return "repeat"
        case .singleLoop: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    private var modeLabel: String {
        switch vm.playMode {
        case .sequential: return "列表循环"
        case .singleLoop: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            transport
            Rectangle().fill(vm.theme.border).frame(width: 1, height: 25)
            nowPlaying.frame(minWidth: 200, maxWidth: .infinity)
            utilities
        }
        .padding(.horizontal, 14).frame(height: 58)
        .modifier(ShellGlass(tint: vm.theme.playerPillGlassTint, border: vm.theme.playerPillBorder, radius: 29))
    }

    private var transport: some View {
        HStack(spacing: 3) {
            ShellIconButton(symbol: modeSymbol, label: "\(modeLabel)，点击切换", tint: vm.theme.textSecondary, size: 26, action: vm.cyclePlayMode)
            ShellIconButton(symbol: "backward.end.fill", label: "上一首", tint: vm.theme.iconFill, size: 28, action: vm.playPrevious)
                .disabled(vm.queue.isEmpty).keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            ShellIconButton(symbol: vm.isPlaying ? "pause.fill" : "play.fill", label: vm.isPlaying ? "暂停" : "播放",
                            tint: .white, size: 34, action: vm.togglePlayPause)
                .background(vm.theme.accent, in: Circle()).disabled(vm.currentTrack == nil)
                .keyboardShortcut("p", modifiers: [.command, .option])
            ShellIconButton(symbol: "forward.end.fill", label: "下一首", tint: vm.theme.iconFill, size: 28, action: vm.playNext)
                .disabled(vm.queue.isEmpty).keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
    }

    private var nowPlaying: some View {
        HStack(spacing: 10) {
            Button { vm.isLyricsOpen = true } label: {
                ShellArtwork(url: vm.currentTrack?.thumbCoverUrl ?? "", size: 38, vm: vm, radius: 9.5)
            }
            .buttonStyle(ShellPressStyle()).disabled(vm.currentTrack == nil)
            .help("展开沉浸歌词").accessibilityLabel("展开沉浸歌词")
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    Text(vm.currentTrack?.name ?? "让音乐陪伴此刻")
                        .font(.system(size: 10, weight: .semibold)).lineLimit(1).layoutPriority(1)
                    if let track = vm.currentTrack {
                        Text("·").foregroundStyle(vm.theme.textSecondary)
                        ShellArtistLinks(track: track, vm: vm).font(.system(size: 9))
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Text(shellTimeText(vm.position)).frame(minWidth: 29, alignment: .trailing)
                    ShellSeekBar(position: vm.position, duration: vm.duration, tint: vm.theme.accent,
                                 trackTint: vm.theme.trackBg, seek: vm.seek)
                        .disabled(vm.currentTrack == nil || vm.duration <= 0)
                    Text(shellTimeText(vm.duration)).frame(minWidth: 29, alignment: .leading)
                }
                .font(.system(size: 8, weight: .medium)).monospacedDigit().foregroundStyle(vm.theme.textSecondary)
            }
        }
    }

    private var utilities: some View {
        HStack(spacing: 3) {
            ShellIconButton(symbol: vm.isMuted || vm.volume <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            label: vm.isMuted ? "取消静音" : "静音", tint: vm.theme.textSecondary, size: 24) { vm.isMuted.toggle() }
            Slider(value: $vm.volume, in: 0...1).controlSize(.mini).frame(width: 58).accessibilityLabel("音量")
            ShellIconButton(symbol: vm.currentTrack?.isLiked == true ? "heart.fill" : "heart", label: vm.currentTrack?.isLiked == true ? "取消喜欢" : "喜欢当前歌曲",
                            tint: vm.currentTrack?.isLiked == true ? ThemeTokens.brandCrimson : vm.theme.textSecondary, size: 27) { vm.toggleLike() }
                .disabled(vm.currentTrack == nil)
            Button(action: vm.toggleDesktopLyrics) {
                Text("词").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 28)
                    .foregroundStyle(vm.isDesktopLyricsOpen ? vm.theme.accent : vm.theme.textSecondary)
                    .background(vm.isDesktopLyricsOpen ? vm.theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(ShellPressStyle()).help("桌面歌词").accessibilityLabel("切换桌面歌词")
            .keyboardShortcut("l", modifiers: [.command, .option])
            ShellIconButton(symbol: "list.bullet", label: "待播清单，\(vm.queue.count) 首", tint: vm.isQueueOpen ? vm.theme.accent : vm.theme.textSecondary, size: 28) {
                vm.isQueueOpen.toggle()
            }
            .keyboardShortcut("q", modifiers: [.command, .option])
        }
    }
}

/// 拖动时保留本地预览位置，松手后只发出一次寻址，防止音频回调抢回滑块。
struct ShellSeekBar: View {
    let position: TimeInterval
    let duration: TimeInterval
    let tint: Color
    let trackTint: Color
    var seek: (TimeInterval) -> Void
    @State private var draggingFraction: Double?
    @State private var hovered = false
    @FocusState private var isFocused: Bool

    private var safeDuration: Double { duration.isFinite ? max(0, duration) : 0 }
    private var fraction: Double {
        if let draggingFraction { return draggingFraction }
        return safeDuration > 0 && position.isFinite ? min(1, max(0, position / safeDuration)) : 0
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(trackTint).frame(height: 3)
                Capsule().fill(tint).frame(width: geometry.size.width * fraction, height: 3)
                if hovered || draggingFraction != nil || isFocused {
                    Circle().fill(tint).frame(width: 8, height: 8)
                        .overlay {
                            if isFocused {
                                Circle().strokeBorder(tint, lineWidth: 1)
                                    .frame(width: 12, height: 12)
                            }
                        }
                        .offset(x: max(0, min(geometry.size.width - 8, geometry.size.width * fraction - 4)))
                }
            }
            .frame(height: 16).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    draggingFraction = min(1, max(0, value.location.x / max(1, geometry.size.width)))
                }
                .onEnded { value in
                    let target = min(1, max(0, value.location.x / max(1, geometry.size.width)))
                    seek(target * safeDuration)
                    draggingFraction = nil
                })
            .onHover { hovered = $0 }
        }
        .frame(height: 16)
        .focusable()
        // 保留键盘寻址，用进度圆点提示焦点，避免系统蓝框包住整条轨道。
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.leftArrow) { seek(max(0, position - 5)); return .handled }
        .onKeyPress(.rightArrow) { seek(min(safeDuration, position + 5)); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(shellTimeText(fraction * safeDuration))，共 \(shellTimeText(safeDuration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(safeDuration, position + 5))
            case .decrement: seek(max(0, position - 5))
            @unknown default: break
            }
        }
        .onChange(of: duration) { _, _ in draggingFraction = nil }
    }
}
