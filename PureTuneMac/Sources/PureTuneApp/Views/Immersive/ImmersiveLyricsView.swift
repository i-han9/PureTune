import SwiftUI
import PureTuneCore

/// Apple Music 风格沉浸式双语歌词页：
/// - 双栏看词模式下左栏播控与顶栏 100% 高对比清晰常驻（仅在点击封面进入「纯享封面模式」后闲置才自动隐栏）；
/// - 强制深色渲染环境与无旋钮流体弹性白胶囊滑轨，彻底杜绝主壳浅色主题染色变黑；
/// - 右上角内置轻量毛玻璃字号 (A−/A+) 与词轴偏移 (−0.5s/+0.5s) 快捷校准胶囊。
struct ImmersiveLyricsView: View {
    @ObservedObject var vm: PlayerViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusIdleHidden = false
    @State private var idleTask: Task<Void, Never>?
    @State private var seeking = false
    @State private var adjustingVolume = false
    @State private var previewPosition = 0.0
    @State private var qualityOpen = false

    private var transition: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.46, dampingFraction: 0.88)
    }
    private var motionEnabled: Bool { !vm.isLowPowerMode && vm.settings.enableAmbientMotion && !reduceMotion }
    private var draggingSlider: Bool { seeking || adjustingVolume }
    private var safeDuration: Double { vm.duration.isFinite ? max(0, vm.duration) : 0 }
    private var playbackPosition: Double { vm.position.isFinite ? min(safeDuration, max(0, vm.position)) : 0 }

    /// 双栏看词模式下控件始终清晰常驻；仅在纯享封面模式下静止满 3.5s 才进入纯净无栏态
    private var chromeVisible: Bool {
        !vm.isCoverFocusMode || !focusIdleHidden
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ImmersiveAtmosphere(
                    palette: vm.coverPalette,
                    peak: motionEnabled ? vm.audioPeakLevel : 0,
                    motionEnabled: motionEnabled
                )

                content(size: geometry.size)

                toolbar
                    .padding(.leading, 84)
                    .padding(.top, 20)
                    .padding(.trailing, 28)
                    .opacity(chromeVisible ? 1 : 0)
                    .allowsHitTesting(chromeVisible)
                    .accessibilityHidden(!chromeVisible)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active = phase { wakeControls() }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .tint(.white)
        .onAppear { wakeControls() }
        .onDisappear { idleTask?.cancel() }
        .onChange(of: qualityOpen) { _, _ in wakeControls() }
        .onChange(of: vm.isCoverFocusMode) { _, focused in
            if !focused {
                idleTask?.cancel()
                focusIdleHidden = false
            } else {
                wakeControls()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pureTuneDismissTransientUI)) { notification in
            guard let request = notification.object as? PureTuneEscapeRequest,
                  request.vm === vm, qualityOpen else { return }
            qualityOpen = false
            request.handled = true
        }
    }

    private func content(size: CGSize) -> some View {
        let width = max(0, size.width - 72)
        let height = max(0, size.height - 96)
        let leftWidth = width * 0.44
        return ZStack(alignment: .leading) {
            LyricScrollView(vm: vm)
                .frame(width: width * 0.56, height: height)
                .offset(x: leftWidth + (vm.isCoverFocusMode ? 36 : 0))
                .opacity(vm.isCoverFocusMode ? 0 : 1)
                .allowsHitTesting(!vm.isCoverFocusMode)
                .accessibilityHidden(vm.isCoverFocusMode)

            leftColumn(width: leftWidth, height: height)
                .frame(width: leftWidth, height: height)
                .offset(x: vm.isCoverFocusMode ? (width - leftWidth) / 2 : 0)
        }
        .frame(width: width, height: height, alignment: .leading)
        .padding(.horizontal, 36)
        .padding(.top, 78)
        .padding(.bottom, 18)
        .animation(transition, value: vm.isCoverFocusMode)
    }

    // MARK: - 顶部左区操作栏 + 右上角轻量字号与词轴校准胶囊
    private var toolbar: some View {
        HStack(spacing: 10) {
            capsule("收起歌词", symbol: "chevron.down") { vm.isLyricsOpen = false }
            capsule("桌面歌词 · \(vm.isDesktopLyricsOpen ? "开" : "关")", symbol: "rectangle.on.rectangle") {
                vm.toggleDesktopLyrics()
            }
            if vm.isDesktopLyricsOpen {
                capsule(
                    "鼠标穿透 · \(vm.settings.desktopLyricsClickThrough ? "开" : "关")",
                    symbol: vm.settings.desktopLyricsClickThrough ? "lock.fill" : "cursorarrow"
                ) {
                    vm.toggleDesktopLyricsClickThrough()
                }
            }

            Spacer(minLength: 12)

            if !vm.isCoverFocusMode {
                lyricsTunerCapsule
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .trailing)))
            }
        }
    }

    private var lyricsTunerCapsule: some View {
        let currentSize = Int((vm.settings.immersiveLyricsFontSize.isFinite ? vm.settings.immersiveLyricsFontSize : 29).rounded())
        let offset = vm.lyricsOffsetSeconds
        let hasOffset = abs(offset) >= 0.05
        let offsetText = String(format: "%+.1fs", offset)

        return HStack(spacing: 8) {
            // 字号微调组
            HStack(spacing: 4) {
                tunerMiniBtn("A−", help: "缩小歌词字号") { vm.adjustImmersiveFontSize(by: -2) }
                    .disabled(currentSize <= 18)
                Text("\(currentSize)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(minWidth: 20)
                tunerMiniBtn("A+", help: "放大歌词字号") { vm.adjustImmersiveFontSize(by: 2) }
                    .disabled(currentSize >= 42)
            }

            Rectangle()
                .fill(.white.opacity(0.18))
                .frame(width: 1, height: 13)

            // 词轴提前/延后校准组
            HStack(spacing: 4) {
                Text("词轴")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                tunerMiniBtn("−0.5s", help: "歌词延后 0.5 秒") { vm.adjustLyricsOffset(by: -0.5) }
                Button {
                    wakeControls()
                    vm.resetLyricsOffset()
                } label: {
                    Text(hasOffset ? offsetText : "0.0s")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(hasOffset ? Color(red: 1.0, green: 0.86, blue: 0.48) : .white.opacity(0.82))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(hasOffset ? .white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("点击重置词轴偏移为 0.0s")
                tunerMiniBtn("+0.5s", help: "歌词提前 0.5 秒") { vm.adjustLyricsOffset(by: 0.5) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.white.opacity(0.11), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
    }

    private func tunerMiniBtn(_ label: String, help: String, action: @escaping () -> Void) -> some View {
        Button {
            wakeControls()
            action()
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func capsule(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            wakeControls()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.94))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.white.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 左栏大封面、曲目信息与高对比 Apple Music 流体播控
    private func leftColumn(width: CGFloat, height: CGFloat) -> some View {
        let coverSize = max(96, min(352, width - 56, (height - 238) / 1.14))
        let pulse = motionEnabled && vm.isPlaying ? min(1, max(0, vm.audioPeakLevel)) * 0.012 : 0
        return VStack(spacing: 0) {
            Spacer(minLength: 6)
            Button {
                wakeControls()
                withAnimation(transition) { vm.isCoverFocusMode.toggle() }
            } label: {
                ZStack {
                    BigCoverAura(palette: vm.coverPalette, focused: vm.isCoverFocusMode)
                    cover
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.18)))
                        .shadow(color: .black.opacity(0.42), radius: 26, y: 15)
                }
                .frame(width: coverSize, height: coverSize)
                .scaleEffect((vm.isPlaying ? 1.0 + pulse : 0.91) * (vm.isCoverFocusMode ? 1.16 : 1))
                .animation(reduceMotion || vm.isLowPowerMode ? nil : .spring(response: 0.46, dampingFraction: 0.88), value: vm.isPlaying)
                .animation(motionEnabled ? .easeOut(duration: 0.25) : nil, value: pulse)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(vm.isCoverFocusMode ? "返回双栏歌词" : "进入纯享封面模式")
            .help(vm.isCoverFocusMode ? "点击封面返回歌词" : "点击封面进入纯享模式")
            .padding(.bottom, vm.isCoverFocusMode ? 34 : 22)

            trackInformation

            playbackControls
                .padding(.top, 18)
                .opacity(chromeVisible ? 1 : 0)
                .allowsHitTesting(chromeVisible)
                .accessibilityHidden(!chromeVisible)

            Spacer(minLength: 6)
        }
        .frame(maxWidth: max(0, min(420, width - 20)))
    }

    @ViewBuilder private var cover: some View {
        if let image = vm.currentCoverImage {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
        } else {
            CachedAsyncImage(url: vm.currentTrack?.coverUrl ?? "", decodeSize: 640, cache: vm.imageCache) {
                ZStack {
                    vm.coverPalette.secondary.swiftUIColor
                    Image(systemName: "music.note")
                        .font(.system(size: 64, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
    }

    private var trackInformation: some View {
        VStack(spacing: 7) {
            Text(vm.currentTrack?.name ?? "PureTune")
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.35)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            if let track = vm.currentTrack {
                HStack(spacing: 5) {
                    Button {
                        vm.openArtist(
                            id: track.primaryArtistId,
                            externalId: track.externalArtistId,
                            name: track.primaryArtistName.isEmpty ? track.artists : track.primaryArtistName,
                            source: track.source
                        )
                        vm.isLyricsOpen = false
                    } label: {
                        Text(track.artists.isEmpty ? "未知歌手" : track.artists)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    Text("—")
                        .foregroundStyle(.white.opacity(0.45))
                    Button {
                        vm.openAlbumForTrack(track)
                        vm.isLyricsOpen = false
                    } label: {
                        Text(track.album.isEmpty ? "未知专辑" : track.album)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
    }

    private var playbackControls: some View {
        let currentProgress = safeDuration > 0 ? ((seeking ? previewPosition : playbackPosition) / safeDuration) : 0
        return VStack(spacing: 15) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    AppleMusicFluidTrack(
                        progress: currentProgress,
                        enabled: safeDuration > 0,
                        accessibilityTitle: "播放进度"
                    ) { ratio, finished in
                        let sec = min(safeDuration, max(0, ratio * safeDuration))
                        previewPosition = sec
                        seeking = !finished
                        if finished {
                            vm.seek(to: sec)
                        }
                        wakeControls()
                    }

                    if vm.hasLyricsTranslation {
                        Button {
                            vm.toggleTranslation()
                            wakeControls()
                        } label: {
                            Text("译")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white.opacity(vm.settings.showLyricsTranslation ? 1.0 : 0.62))
                                .frame(width: 26, height: 26)
                                .background(
                                    .white.opacity(vm.settings.showLyricsTranslation ? 0.24 : 0.09),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(.white.opacity(vm.settings.showLyricsTranslation ? 0.36 : 0.14))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(vm.settings.showLyricsTranslation ? "隐藏译文" : "显示译文")
                    }
                }

                HStack {
                    Text(time(seeking ? previewPosition : playbackPosition))
                        .foregroundStyle(.white.opacity(0.76))
                    Spacer()
                    Button {
                        qualityOpen.toggle()
                        wakeControls()
                    } label: {
                        HStack(spacing: 4) {
                            Text(vm.actualQualityBadge)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 7, weight: .bold))
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $qualityOpen, arrowEdge: .bottom) {
                        QualitySelectorPopover(vm: vm) { qualityOpen = false }
                            .onExitCommand { qualityOpen = false }
                    }
                    Spacer()
                    Text(time(safeDuration))
                        .foregroundStyle(.white.opacity(0.76))
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
            }

            HStack(spacing: 0) {
                icon(modeIcon, label: "切换播放模式", size: 16, opacity: 0.82) { vm.cyclePlayMode() }
                Spacer()
                icon("backward.fill", label: "上一首", size: 22, opacity: 0.95) { vm.playPrevious() }
                Spacer()
                icon(vm.isPlaying ? "pause.fill" : "play.fill", label: vm.isPlaying ? "暂停" : "播放", size: 34, opacity: 1.0) {
                    vm.togglePlayPause()
                }
                Spacer()
                icon("forward.fill", label: "下一首", size: 22, opacity: 0.95) { vm.playNext() }
                Spacer()
                icon(
                    vm.currentTrack?.isLiked == true ? "heart.fill" : "heart",
                    label: "喜欢 / 取消喜欢",
                    size: 18,
                    tint: vm.currentTrack?.isLiked == true ? ThemeTokens.brandCrimson : .white.opacity(0.84)
                ) {
                    vm.toggleLike()
                }
            }

            HStack(spacing: 11) {
                Button {
                    vm.isMuted.toggle()
                    wakeControls()
                } label: {
                    Image(systemName: vm.isMuted ? "speaker.slash.fill" : "speaker.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(vm.isMuted ? "取消静音" : "静音")

                AppleMusicFluidTrack(
                    progress: vm.isMuted ? 0 : vm.volume,
                    enabled: true,
                    accessibilityTitle: "音量"
                ) { ratio, finished in
                    adjustingVolume = !finished
                    vm.volume = ratio
                    wakeControls()
                }

                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
        .padding(.horizontal, 18)
    }

    private var modeIcon: String {
        switch vm.playMode {
        case .sequential: return "repeat"
        case .singleLoop: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    private func icon(
        _ symbol: String,
        label: String,
        size: CGFloat,
        opacity: Double = 1.0,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            wakeControls()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? .white.opacity(opacity))
                .frame(width: max(32, size + 12), height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func time(_ seconds: Double) -> String {
        let value = Int(min(359_999, max(0, seconds.isFinite ? seconds : 0)))
        return value >= 3600
            ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
            : String(format: "%02d:%02d", value / 60, value % 60)
    }

    private func wakeControls() {
        idleTask?.cancel()
        if focusIdleHidden {
            withAnimation(.easeOut(duration: 0.22)) { focusIdleHidden = false }
        }
        // 仅在纯享封面模式下启动 3.5s 静止自动隐藏计时器；双栏歌词模式下永不自动变暗消失
        guard vm.isCoverFocusMode && !draggingSlider && !qualityOpen else { return }
        idleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled && vm.isCoverFocusMode && !draggingSlider && !qualityOpen else { return }
            withAnimation(.easeOut(duration: 0.35)) { focusIdleHidden = true }
        }
    }
}

/// Apple Music 原生无旋钮流体弹性白胶囊滑轨（常态 4.5pt 柔和细轨，悬停或拖拽时弹簧膨胀至 8pt 并提亮纯白）
private struct AppleMusicFluidTrack: View {
    let progress: Double
    let enabled: Bool
    let accessibilityTitle: String
    let onScrub: (_ ratio: Double, _ finished: Bool) -> Void

    @State private var hovered = false
    @State private var dragging = false

    private var clamped: Double {
        progress.isFinite ? min(1, max(0, progress)) : 0
    }

    private var expanded: Bool {
        enabled && (hovered || dragging)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let trackH: CGFloat = expanded ? 8.0 : 4.5
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(expanded ? 0.28 : 0.22))
                    .frame(height: trackH)

                Capsule()
                    .fill(.white.opacity(expanded ? 0.98 : 0.86))
                    .frame(width: max(trackH, w * clamped), height: trackH)
                    .shadow(color: .white.opacity(expanded ? 0.32 : 0), radius: 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        dragging = true
                        let ratio = min(1, max(0, Double(value.location.x / w)))
                        onScrub(ratio, false)
                    }
                    .onEnded { value in
                        guard enabled else { return }
                        let ratio = min(1, max(0, Double(value.location.x / w)))
                        dragging = false
                        onScrub(ratio, true)
                    }
            )
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: expanded)
        }
        .frame(height: 16)
        .onHover { hovered = $0 }
        .opacity(enabled ? 1.0 : 0.45)
        .accessibilityLabel(accessibilityTitle)
    }
}
