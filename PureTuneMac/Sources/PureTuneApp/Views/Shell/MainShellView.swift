import SwiftUI

/// 主壳只负责页面与浮层编排；窗口交通灯、应用生命周期由宿主入口管理。
struct MainShellView: View {
    @ObservedObject var vm: PlayerViewModel
    @Environment(\.shellReduceMotion) private var reduceMotion

    private var modalOpen: Bool { vm.isSettingsOpen || vm.isLoginModalOpen || vm.isArtistBioOpen }

    var body: some View {
        ZStack {
            LinearGradient(colors: [vm.theme.shellStart, vm.theme.shellMid, vm.theme.shellEnd],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()

            ZStack(alignment: .topLeading) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, vm.isSidebarCollapsed ? 0 : 276)
                    .accessibilityIdentifier("shell.content")

                SidebarView(vm: vm)
                    .frame(width: 248)
                    .padding(.leading, 14).padding(.top, 36).padding(.bottom, 14)
                    .offset(x: vm.isSidebarCollapsed && !reduceMotion ? -280 : 0)
                    .opacity(vm.isSidebarCollapsed ? 0 : 1)
                    .allowsHitTesting(!vm.isSidebarCollapsed)
                    .accessibilityHidden(vm.isSidebarCollapsed)
                    .accessibilityIdentifier("shell.sidebar")

                if vm.isSidebarCollapsed {
                    sidebarControls
                        .padding(.leading, 84).padding(.top, 12)
                }

                topControls.frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 24).padding(.top, 14)

                VStack {
                    Spacer(minLength: 0)
                    FloatingPlayerPill(vm: vm)
                        .frame(maxWidth: 760).frame(height: 58)
                        .padding(.leading, vm.isSidebarCollapsed ? 28 : 278)
                        .padding(.trailing, 28)
                        .padding(.bottom, 16)
                }
                .frame(maxWidth: .infinity)
            }
            .background {
                Button("") { vm.focusSidebarSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                    .hidden().accessibilityHidden(true)
            }
            .disabled(modalOpen)
            .accessibilityHidden(modalOpen)

            if vm.isQueueOpen {
                QueueDrawerOverlay(vm: vm)
                    .transition(reduceMotion ? .opacity : .offset(x: 360).combined(with: .opacity))
                    .disabled(modalOpen).accessibilityHidden(modalOpen)
            }
            if vm.isSettingsOpen { SettingsModal(vm: vm).zIndex(3) }
            if vm.isArtistBioOpen { ArtistBioModal(vm: vm).zIndex(4) }
            if vm.isLoginModalOpen { QrLoginModal(vm: vm).zIndex(5) }
            if let toast = vm.toastMessage {
                VStack {
                    Text(toast).font(.system(size: 12, weight: .medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(vm.theme.border))
                        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                        .padding(.top, 14)
                    Spacer()
                }
                .padding(.horizontal, 280)
                .allowsHitTesting(false)
                .transition(.opacity).zIndex(10)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .ignoresSafeArea(.container)
        .foregroundStyle(vm.theme.textPrimary)
        .tint(vm.theme.accent)
        .preferredColorScheme(vm.theme.isLight ? .light : .dark)
        .animation(.easeInOut(duration: 0.38), value: vm.settings.themePreset)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.92), value: vm.isQueueOpen)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 1), value: vm.isSidebarCollapsed)
        .onExitCommand {
            if vm.isLoginModalOpen { vm.closeLoginModal() }
            else if vm.isArtistBioOpen { vm.isArtistBioOpen = false }
            else if vm.isSettingsOpen { vm.isSettingsOpen = false }
            else if vm.isQueueOpen { vm.isQueueOpen = false }
            else { vm.isSearchSuggestVisible = false }
        }
    }

    @ViewBuilder private var content: some View {
        switch vm.activeRoute {
        case .discover: DiscoverView(vm: vm)
        case .artist: ArtistProfileView(vm: vm)
        default: TrackListView(vm: vm)
        }
    }

    private var chromeButtonFill: Color {
        vm.theme.isLight ? Color.white.opacity(0.94) : Color.white.opacity(0.08)
    }

    private var sidebarControls: some View {
        HStack(spacing: 8) {
            ShellIconButton(symbol: "sidebar.left", label: vm.isSidebarCollapsed ? "展开侧栏" : "收起侧栏",
                            tint: vm.theme.iconFill, size: 30, action: vm.toggleSidebar)
                .background(chromeButtonFill, in: Circle())
                .overlay(Circle().strokeBorder(vm.theme.border, lineWidth: 1))
                .shadow(color: .black.opacity(vm.theme.isLight ? 0.04 : 0.18), radius: 6, y: 2)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .accessibilityValue(vm.isSidebarCollapsed ? "已收起" : "已展开")
                .accessibilityIdentifier("shell.sidebar.toggle")
            if vm.isSidebarCollapsed {
                ShellIconButton(symbol: "arrow.left", label: "返回上一页", tint: vm.theme.iconFill,
                                size: 30, action: vm.navigateBack)
                    .background(chromeButtonFill, in: Circle())
                    .overlay(Circle().strokeBorder(vm.theme.border, lineWidth: 1))
                    .shadow(color: .black.opacity(vm.theme.isLight ? 0.04 : 0.18), radius: 6, y: 2)
                    .disabled(!vm.canGoBack).opacity(vm.canGoBack ? 1 : 0.3)
                    .keyboardShortcut("[", modifiers: .command)
            }
        }
    }

    private var topControls: some View {
        HStack(spacing: 10) {
            if vm.isSidebarLoading || vm.isTrackListLoading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("正在加载").font(.system(size: 10))
                }
                .padding(.horizontal, 12).frame(height: 28)
                .background(chromeButtonFill, in: Capsule())
                .overlay(Capsule().strokeBorder(vm.theme.border, lineWidth: 1))
            }
            ShellIconButton(symbol: "gearshape", label: "偏好设置", tint: vm.theme.iconFill) {
                vm.isSettingsOpen = true
            }
            .background(chromeButtonFill, in: Circle())
            .overlay(Circle().strokeBorder(vm.theme.border, lineWidth: 1))
            .shadow(color: .black.opacity(vm.theme.isLight ? 0.04 : 0.18), radius: 6, y: 2)
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}
