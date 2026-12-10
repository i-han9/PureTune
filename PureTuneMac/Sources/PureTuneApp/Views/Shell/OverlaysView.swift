import SwiftUI
import PureTuneCore

struct QueueDrawerOverlay: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("待播清单").font(.system(size: 20, weight: .bold))
                        Text("\(vm.queueSourceName) · \(vm.queue.count) 首")
                            .font(.system(size: 11)).foregroundStyle(vm.theme.textSecondary).lineLimit(1)
                    }
                    Spacer()
                    ShellIconButton(symbol: "trash", label: "清空待播曲目，保留当前歌曲", tint: vm.theme.textSecondary, action: clearUpcoming)
                        .disabled(vm.queue.isEmpty)
                    ShellIconButton(symbol: "xmark", label: "关闭待播清单", tint: vm.theme.textSecondary) { vm.isQueueOpen = false }
                }.padding(20)
                Divider().overlay(vm.theme.border)
                if vm.queue.isEmpty {
                    ShellEmptyState(symbol: "text.line.first.and.arrowtriangle.forward", title: "队列还是空的", detail: "选一首喜欢的歌曲开始播放")
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 4) {
                                ForEach(Array(vm.queue.enumerated()), id: \.offset) { index, track in
                                    queueRow(track).id(index)
                                }
                            }.padding(12)
                        }
                        .onAppear { scrollToCurrent(proxy) }
                        .onChange(of: vm.currentTrack?.identity) { _, _ in scrollToCurrent(proxy) }
                    }
                }
            }
            .frame(width: 340)
            .modifier(ShellGlass(tint: vm.theme.queuePanelBg, border: vm.theme.border, radius: 22))
            .padding(.trailing, 14).padding(.top, 56).padding(.bottom, 92)
        }
    }

    private func queueRow(_ track: TrackItem) -> some View {
        let current = vm.currentTrack?.identity == track.identity
        return Button {
            Task { await vm.playTrack(track, inQueue: vm.queue, sourceName: vm.queueSourceName) }
        } label: {
            HStack(spacing: 10) {
                ShellArtwork(url: track.thumbCoverUrl, size: 38, vm: vm)
                VStack(alignment: .leading, spacing: 5) {
                    Text(track.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(current ? ThemeTokens.brandCrimson : vm.theme.textPrimary)
                    Text(track.artists).font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if current { ShellEqualizer(playing: vm.isPlaying && !vm.isLowPowerMode) }
                else { Text(track.durationText).font(.system(size: 10)).monospacedDigit().foregroundStyle(vm.theme.textSecondary) }
            }
            .padding(9)
            .background(current ? ThemeTokens.brandCrimson.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(ShellPressStyle())
        .accessibilityAddTraits(current ? [.isSelected] : [])
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        if let index = vm.queue.firstIndex(where: { $0.identity == vm.currentTrack?.identity }) {
            proxy.scrollTo(index, anchor: .center)
        }
    }

    private func clearUpcoming() {
        // 引擎的选择接口至少保留一首歌，清除待播项时同步两个队列，避免下一首回到旧列表。
        guard let current = vm.currentTrack else {
            vm.audioEngine.stop()
            vm.queue = []
            return
        }
        vm.audioEngine.setQueueAndSelect([current], selected: current)
        vm.queue = vm.audioEngine.queue
        vm.showToast("已清空待播曲目，保留当前歌曲")
    }
}

/// 统一的应用内模态容器，限制高度并拦截背景操作；长内容在容器内部滚动。
struct ShellModal<Content: View>: View {
    let title: String
    let theme: ThemeTokens
    var width: CGFloat = 620
    var close: () -> Void
    @ViewBuilder var content: () -> Content
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(theme.isLight ? 0.18 : 0.42)
                    .ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: close)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        ShellIconButton(symbol: "xmark", label: "关闭\(title)", tint: theme.textSecondary, action: close)
                            .background(theme.surface, in: Circle())
                        Text(title).font(.system(size: 19, weight: .bold))
                            .accessibilityAddTraits(.isHeader).accessibilityFocused($titleFocused)
                        Spacer()
                    }.padding(22)
                    Divider().overlay(theme.border)
                    ScrollView(.vertical, showsIndicators: false) { content().padding(24).frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollIndicators(.hidden)
                }
                .frame(width: min(width, geometry.size.width - 56))
                .frame(maxHeight: min(760, geometry.size.height - 56))
                .fixedSize(horizontal: false, vertical: true)
                .background(theme.settingsBg, in: RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(theme.border))
                .shadow(color: .black.opacity(0.2), radius: 36, y: 16)
                .padding(28)
                .onAppear { titleFocused = true }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .foregroundStyle(theme.textPrimary)
        .onExitCommand(perform: close)
    }
}

struct QrLoginModal: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        ShellModal(title: vm.loginTargetSource == .netease ? "登录网易云音乐" : "登录 QQ 音乐", theme: vm.theme,
                   width: 420, close: vm.closeLoginModal) {
            VStack(spacing: 20) {
                if vm.loginTargetSource == .qq {
                    Picker("扫码方式", selection: Binding(get: { vm.qqLoginChannel }, set: vm.switchQQLoginChannel)) {
                        ForEach(QQLoginChannel.allCases) { channel in Text(channel.rawValue).tag(channel) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 18).fill(.white)
                    if let image = vm.qrCodeImage {
                        Image(nsImage: image).resizable().interpolation(.none).scaledToFit().padding(14)
                            .opacity(vm.isQrExpired ? 0.12 : 1)
                    } else if !vm.isQrExpired {
                        ProgressView().tint(.gray)
                    }
                    if vm.isQrExpired {
                        VStack(spacing: 12) {
                            Image(systemName: "arrow.clockwise").font(.system(size: 28)).foregroundStyle(vm.theme.accent)
                            ShellPillButton(title: "刷新二维码", symbol: "arrow.clockwise", theme: vm.theme, prominent: true,
                                            action: vm.refreshLoginQrCode)
                        }
                    }
                }
                .frame(width: 224, height: 224)
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(vm.theme.border))
                .accessibilityLabel(vm.isQrExpired ? "二维码已过期" : "使用手机应用扫描此二维码")
                Text(vm.qrStatusText).font(.system(size: 12, weight: .medium))
                    .multilineTextAlignment(.center)
                Text("在手机上确认后，将自动同步你的音乐库")
                    .font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                if !vm.isQrExpired {
                    Button("重新获取二维码", action: vm.refreshLoginQrCode)
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(vm.theme.accent)
                }
            }.frame(maxWidth: .infinity)
        }
    }
}

struct ArtistBioModal: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        ShellModal(title: "关于 \(vm.artistName)", theme: vm.theme, close: { vm.isArtistBioOpen = false }) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    ShellArtwork(url: vm.artistAvatarUrl, size: 64, vm: vm, radius: 32)
                    Text(vm.artistName).font(.system(size: 24, weight: .bold))
                }
                Text(biography).font(.system(size: 13)).lineSpacing(7).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var biography: String {
        if !vm.artistFullBio.isEmpty { return vm.artistFullBio }
        return vm.artistBrief.isEmpty ? "这位艺人还没有公开的传记。让音乐替他们说话。" : vm.artistBrief
    }
}

struct SettingsModal: View {
    @ObservedObject var vm: PlayerViewModel
    @State private var advancedExpanded = false
    @State private var manualCookie = ""

    var body: some View {
        ShellModal(title: "偏好设置", theme: vm.theme, width: 680, close: { vm.isSettingsOpen = false }) {
            VStack(alignment: .leading, spacing: 26) {
                appearance
                playback
                performance
                accounts
                about
            }
        }
        .onAppear(perform: vm.refreshDiagnostics)
        .onDisappear { manualCookie = "" }
    }

    private var appearance: some View {
        settingsGroup("外观与氛围", symbol: "paintpalette", number: "01") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(ThemePresetKey.allCases) { preset in
                    themeCard(preset)
                }
            }
            Divider()
            Toggle("非当前歌词的景深模糊", isOn: setting(\.enableLyricBlur))
                .toggleStyle(.switch).controlSize(.small)
        }
    }

    private func themeCard(_ preset: ThemePresetKey) -> some View {
        let tokens = ThemeTokens.resolve(preset: preset.rawValue, coverPalette: vm.coverPalette)
        let selected = ThemePresetKey.normalize(vm.settings.themePreset) == preset
        return Button { vm.applyThemePreset(preset) } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [tokens.shellStart, tokens.shellMid, tokens.shellEnd], startPoint: .topLeading, endPoint: .bottomTrailing)
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 5).fill(tokens.sidebarGlassTint)
                            .overlay(alignment: .top) { Capsule().fill(tokens.accent).frame(height: 4).padding(6) }
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 5) {
                            Capsule().fill(tokens.textPrimary.opacity(0.65)).frame(width: 48, height: 4)
                            RoundedRectangle(cornerRadius: 5).fill(tokens.accentSoft).frame(height: 21)
                            HStack(spacing: 5) {
                                ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 3).fill(tokens.surface) }
                            }
                        }
                    }.padding(9).padding(.bottom, 12)
                    Capsule().fill(tokens.playerPillGlassTint)
                        .overlay(Capsule().strokeBorder(tokens.playerPillBorder))
                        .frame(height: 9).padding(.horizontal, 22).padding(.bottom, 7)
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(tokens.accent)
                            .background(.white, in: Circle()).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(6)
                    }
                }
                .frame(height: 78).clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? vm.theme.accent : vm.theme.border, lineWidth: selected ? 2 : 1))
                Text(preset.displayTitle).font(.system(size: 11, weight: .semibold))
                Text(preset.displaySubtitle).font(.system(size: 9)).foregroundStyle(vm.theme.textSecondary)
            }
        }
        .buttonStyle(ShellPressStyle()).accessibilityLabel(preset.displayTitle + "，" + preset.displaySubtitle)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var playback: some View {
        settingsGroup("播放与音质", symbol: "waveform", number: "02") {
            Text("暂停柔和淡出").font(.system(size: 12, weight: .medium))
            Picker("暂停柔和淡出", selection: Binding(get: { vm.settings.pauseFadeMs }, set: vm.setPauseFadeMs)) {
                Text("关闭").tag(0)
                Text("0.4s").tag(400)
                Text("0.65s").tag(650)
                Text("1.0s").tag(1000)
            }.pickerStyle(.segmented).labelsHidden()
            Divider()
            qualityPicker(.netease, title: "网易云默认音质", keyPath: \.quality)
            qualityPicker(.qq, title: "QQ 音乐默认音质", keyPath: \.qqQuality)
            Divider()
            Toggle("macOS 菜单栏播放控制", isOn: setting(\.showMenuBarControl))
                .toggleStyle(.switch).controlSize(.small)
        }
    }

    private func qualityPicker(_ source: MusicSource, title: String, keyPath: WritableKeyPath<AppSettings, AudioQuality>) -> some View {
        Picker(title, selection: setting(keyPath)) {
            ForEach(AudioQuality.allCases, id: \.rawValue) { quality in
                Text(quality.displayName(for: source)).tag(quality)
            }
        }.pickerStyle(.menu)
    }

    private var performance: some View {
        settingsGroup("性能与存储", symbol: "gauge.with.dots.needle.67percent", number: "03") {
            HStack {
                Text("动画刷新率")
                Spacer()
                Picker("动画刷新率", selection: Binding(get: { vm.settings.targetFps }, set: vm.setTargetFps)) {
                    Text("60 Hz").tag(60)
                    Text("120 Hz").tag(120)
                    Text("144 Hz").tag(144)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
            }
            if vm.isLowPowerMode {
                Text("低功耗模式已启用，后台动画将自动降频").font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
            }
            Divider()
            HStack {
                Label(String(format: "当前进程内存  %.1f MB", vm.processMemoryMB), systemImage: "memorychip")
                    .monospacedDigit()
                Spacer()
                Button("立即释放内存", action: vm.trimMemoryNow).buttonStyle(.bordered)
            }
            HStack {
                Text(vm.diskCacheSummary).font(.system(size: 11)).foregroundStyle(vm.theme.textSecondary)
                Spacer()
                Button("清理封面缓存", action: vm.clearCoverDiskCacheNow).buttonStyle(.bordered)
            }
            Button(action: vm.openAppDataInFinder) {
                Label("在 Finder 中打开数据目录", systemImage: "folder")
            }.buttonStyle(.plain).foregroundStyle(vm.theme.accent)
        }
    }

    private var accounts: some View {
        settingsGroup("账号与同步", symbol: "person.crop.circle", number: "04") {
            accountRow(.netease, title: "网易云音乐", loggedIn: vm.neteaseUser.isLoggedIn, nickname: vm.neteaseUser.nickname)
            Divider()
            accountRow(.qq, title: "QQ 音乐", loggedIn: vm.qqLoggedIn, nickname: vm.qqNickname)
            Divider()
            DisclosureGroup("高级：手动粘贴 QQ 音乐 Cookie", isExpanded: $advancedExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField("粘贴包含 qqmusic_key 或 qm_keyst 的 Cookie", text: $manualCookie)
                        .textFieldStyle(.roundedBorder).accessibilityLabel("QQ 音乐 Cookie")
                    HStack {
                        Text("凭据仅由本机账号服务保存").font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                        Spacer()
                        Button("保存 Cookie") {
                            let cookie = manualCookie.trimmingCharacters(in: .whitespacesAndNewlines)
                            vm.saveManualQQCookie(cookie)
                            manualCookie = ""
                        }
                        .buttonStyle(.borderedProminent).disabled(manualCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding(.top, 10)
            }.font(.system(size: 11))
        }
    }

    private func accountRow(_ source: MusicSource, title: String, loggedIn: Bool, nickname: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: source == .netease ? "music.note" : "music.note.list")
                .foregroundStyle(vm.theme.accent).frame(width: 30, height: 30)
                .background(vm.theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(loggedIn ? "\(nickname) · 已登录" : "未登录 · 扫码同步歌单与收藏")
                    .font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
            }
            Spacer()
            Button(loggedIn ? "退出登录" : "扫码登录") {
                if loggedIn { vm.logoutSource(source) } else { vm.openLoginModal(for: source) }
            }.buttonStyle(.bordered)
        }
    }

    private var about: some View {
        settingsGroup("快捷键与关于", symbol: "command", number: "05") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                shortcut("搜索", keys: "⌘ F")
                shortcut("偏好设置", keys: "⌘ ,")
                shortcut("播放 / 暂停", keys: "⌥ ⌘ P")
                shortcut("上一首 / 下一首", keys: "⌥ ⌘ ← / →")
                shortcut("桌面歌词", keys: "⌥ ⌘ L")
                shortcut("待播清单", keys: "⌥ ⌘ Q")
                shortcut("返回上一页", keys: "⌘ [")
                shortcut("关闭浮层", keys: "Esc")
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("PureTune for macOS").font(.system(size: 14, weight: .bold, design: .rounded))
                    Text("专注音乐本身 · 原生 SwiftUI 体验").font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                }
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "开发版本")
                    .font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
            }
        }
    }

    private func shortcut(_ title: String, keys: String) -> some View {
        HStack {
            Text(title).font(.system(size: 10))
            Spacer(minLength: 4)
            Text(keys).font(.system(size: 10, weight: .medium, design: .monospaced))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(vm.theme.surface, in: Capsule())
        }
    }

    private func settingsGroup<Content: View>(_ title: String, symbol: String, number: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Text(number).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(vm.theme.accent)
                Label(title, systemImage: symbol).font(.system(size: 15, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 14, content: content)
                .font(.system(size: 12)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(vm.theme.settingsCard, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func setting<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { vm.settings[keyPath: keyPath] }, set: { value in
            vm.settings[keyPath: keyPath] = value
            vm.persistSettings()
        })
    }
}
