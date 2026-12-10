import SwiftUI
import PureTuneCore

struct SidebarView: View {
    @ObservedObject var vm: PlayerViewModel
    @State private var createdExpanded = true
    @State private var collectedExpanded = true
    @State private var albumsExpanded = false
    @FocusState private var searchFocused: Bool

    private var loggedIn: Bool { vm.activeSource == .netease ? vm.neteaseUser.isLoggedIn : vm.qqLoggedIn }

    var body: some View {
        VStack(spacing: 18) {
            brand
            searchField
                .popover(isPresented: suggestionsBinding, arrowEdge: .trailing) { suggestions }
            VStack(spacing: 4) {
                navigationRow("主页", symbol: "safari", selected: vm.activeRoute == .discover, action: vm.navigateToDiscover)
                navigationRow("每日推荐", symbol: "calendar", selected: vm.activeRoute == .dailyRecommend) {
                    vm.openDailyRecommend()
                }
                navigationRow("歌曲漫游", symbol: "infinity", selected: false, action: vm.startPersonalRoaming)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    if vm.isSidebarLoading {
                        ShellLibrarySkeleton(theme: vm.theme)
                    } else {
                        librarySection("创建的歌单", count: vm.createdPlaylists.count, expanded: $createdExpanded) {
                            ForEach(Array(vm.createdPlaylists.enumerated()), id: \.offset) { _, playlist in
                                playlistRow(playlist)
                            }
                        }
                        librarySection("收藏的歌单", count: vm.collectedPlaylists.count, expanded: $collectedExpanded) {
                            ForEach(Array(vm.collectedPlaylists.enumerated()), id: \.offset) { _, playlist in
                                playlistRow(playlist)
                            }
                        }
                        librarySection("收藏的专辑", count: vm.collectedAlbums.count, expanded: $albumsExpanded) {
                            ForEach(Array(vm.collectedAlbums.enumerated()), id: \.offset) { _, album in
                                Button { vm.openAlbum(album) } label: {
                                    libraryRow(cover: album.coverUrl, title: album.name, subtitle: "\(album.size) 首 · \(album.artistName)")
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: .infinity)
            accountCard
        }
        .padding(16)
        .background { SidebarFrostedGlass(theme: vm.theme, coverImage: vm.currentCoverImage) }
        .onChange(of: vm.isSidebarCollapsed) { _, collapsed in
            if collapsed { searchFocused = false }
        }
        .onChange(of: vm.sidebarSearchFocusRequest) { _, _ in
            searchFocused = true
        }
    }

    private var brand: some View {
        HStack(spacing: 9) {
            Button(action: vm.navigateToDiscover) {
                HStack(spacing: 2) {
                    ForEach(Array([7.0, 13, 18, 13, 7].enumerated()), id: \.offset) { _, height in
                        Capsule().fill(.white).frame(width: 2, height: height)
                    }
                }
                .frame(width: 28, height: 28)
                .background(vm.theme.accent, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(ShellPressStyle()).accessibilityLabel("PureTune 主页")
            Text("PureTune").font(.system(size: 20, weight: .bold, design: .rounded)).tracking(-0.5)
            Spacer(minLength: 0)
            ShellIconButton(symbol: "arrow.left", label: "返回上一页", tint: vm.theme.textSecondary, size: 26, action: vm.navigateBack)
                .disabled(!vm.canGoBack).opacity(vm.canGoBack ? 1 : 0.3)
                .keyboardShortcut("[", modifiers: .command)
            ShellIconButton(symbol: "sidebar.left", label: "收起侧栏", tint: vm.theme.textSecondary, size: 26, action: vm.toggleSidebar)
                .opacity(0.72)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .accessibilityIdentifier("shell.sidebar.toggle")
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(vm.theme.textSecondary)
            TextField("搜索歌曲、歌手、专辑...", text: $vm.searchText)
                .textFieldStyle(.plain).font(.system(size: 11))
                .focused($searchFocused)
                .onSubmit { vm.performSearch(); searchFocused = false }
                .onChange(of: vm.searchText) { _, _ in vm.updateSearchSuggestions() }
                .accessibilityLabel("搜索歌曲、歌手、专辑")
            if !vm.searchText.isEmpty {
                Button { vm.searchText = ""; vm.isSearchSuggestVisible = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(vm.theme.textSecondary)
                }.buttonStyle(.plain).help("清空搜索").accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(vm.theme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var suggestionsBinding: Binding<Bool> {
        Binding(get: { vm.isSearchSuggestVisible && vm.activeSource == .netease && searchFocused },
                set: { vm.isSearchSuggestVisible = $0 })
    }

    private var suggestions: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                Text("搜索建议").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(Array(vm.searchSuggestions.keywords.enumerated()), id: \.offset) { _, keyword in
                    Button { vm.performSearch(keyword); searchFocused = false } label: {
                        Label(keyword, systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                    }.buttonStyle(.plain)
                }
                if !vm.searchSuggestions.artists.isEmpty {
                    Divider()
                    Text("艺人").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(vm.searchSuggestions.artists.enumerated()), id: \.offset) { _, artist in
                        Button {
                            vm.isSearchSuggestVisible = false
                            searchFocused = false
                            vm.openArtist(id: artist.id, externalId: artist.externalId, name: artist.name, source: artist.source)
                        } label: {
                            HStack(spacing: 10) {
                                ShellArtwork(url: artist.avatarUrl, size: 32, vm: vm, radius: 16)
                                Text(artist.name).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                if !vm.searchSuggestions.songs.isEmpty {
                    Divider()
                    Text("单曲 · 点击播放").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(vm.searchSuggestions.songs.enumerated()), id: \.offset) { _, track in
                        Button {
                            vm.isSearchSuggestVisible = false
                            searchFocused = false
                            Task { await vm.playTrack(track, inQueue: [track], sourceName: "搜索建议") }
                        } label: {
                            HStack(spacing: 10) {
                                ShellArtwork(url: track.thumbCoverUrl, size: 32, vm: vm, radius: 8)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.name).lineLimit(1)
                                    Text(track.artists).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.fill").foregroundStyle(vm.theme.accent)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(16)
        }
        .frame(width: 320, height: 380)
        .foregroundStyle(vm.theme.textPrimary).background(vm.theme.settingsBg)
        .preferredColorScheme(vm.theme.isLight ? .light : .dark)
    }

    private func navigationRow(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 16)).frame(width: 20)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                Spacer()
            }
            .padding(.horizontal, 16).frame(height: 39)
            .foregroundStyle(selected ? vm.theme.accent : vm.theme.textPrimary)
            .background(selected ? vm.theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 11))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(vm.theme.accent).frame(width: 3, height: 18).padding(.leading, 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ShellPressStyle())
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func librarySection<Content: View>(_ title: String, count: Int, expanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        DisclosureGroup(isExpanded: expanded) {
            VStack(spacing: 3) {
                if count == 0 {
                    Text(loggedIn ? "还没有收藏，去发现喜欢的音乐" : "登录后同步你的音乐库")
                        .font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                } else { content() }
            }
        } label: {
            Text("\(title) (\(count))").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(vm.theme.textSecondary)
        }
        .tint(vm.theme.textSecondary)
    }

    private func playlistRow(_ playlist: PlaylistItem) -> some View {
        Button { vm.openPlaylist(playlist) } label: {
            libraryRow(cover: playlist.thumbCoverUrl, title: playlist.name, subtitle: "\(playlist.trackCount) 首歌曲")
                .background(vm.activeRoute == .playlist(playlist) ? vm.theme.accentSoft : .clear,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    private func libraryRow(cover: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 9) {
            ShellArtwork(url: cover, size: 32, vm: vm, radius: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Text(subtitle).font(.system(size: 9)).foregroundStyle(vm.theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.horizontal, 3).contentShape(Rectangle())
    }

    private var accountCard: some View {
        VStack(spacing: 10) {
            Divider().overlay(vm.theme.border)
            HStack(spacing: 8) {
                Button { vm.openLoginModal(for: vm.activeSource) } label: {
                    HStack(spacing: 8) {
                        ShellArtwork(url: vm.currentSourceAvatarUrl, size: 32, vm: vm, radius: 16)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(vm.currentSourceNickname).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            Text(vm.currentSourceStatusSubtitle).font(.system(size: 9))
                                .foregroundStyle(vm.theme.textSecondary).lineLimit(1)
                        }
                    }
                }.buttonStyle(.plain).help(loggedIn ? "重新扫码登录" : "扫码登录")
                Spacer(minLength: 0)
                if loggedIn {
                    ShellIconButton(symbol: "rectangle.portrait.and.arrow.right", label: "退出当前账号", tint: vm.theme.textSecondary, size: 24) {
                        vm.logoutSource(vm.activeSource)
                    }
                }
            }
            HStack(spacing: 10) {
                Text("音源").font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                Spacer()
                sourceButton(.netease, title: "网易云音乐", resource: "netease_icon.png", fallback: "music.note")
                sourceButton(.qq, title: "QQ 音乐", resource: "qq_icon.png", fallback: "music.note.list")
            }
        }
    }

    private func sourceButton(_ source: MusicSource, title: String, resource: String, fallback: String) -> some View {
        Button { vm.switchSource(source) } label: {
            HStack(spacing: 4) {
                Group {
                    if let image = BundleIconLoader.image(named: resource) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else { Image(systemName: fallback).resizable().scaledToFit() }
                }.frame(width: 16, height: 16)
                Text(source == .netease ? "网易云" : "QQ").font(.system(size: 9, weight: .medium))
            }
            .padding(.horizontal, 7).frame(height: 28)
            .background(vm.activeSource == source ? vm.theme.accentSoft : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(vm.activeSource == source ? vm.theme.accent.opacity(0.6) : .clear))
            .opacity(vm.activeSource == source ? 1 : 0.38)
        }
        .buttonStyle(ShellPressStyle()).help("切换到\(title)").accessibilityLabel(title)
        .accessibilityAddTraits(vm.activeSource == source ? [.isSelected] : [])
    }
}

private struct ShellLibrarySkeleton: View {
    let theme: ThemeTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<6) { index in
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 8).frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().frame(width: index.isMultiple(of: 2) ? 120 : 90, height: 8)
                        Capsule().frame(width: 48, height: 5)
                    }
                }
            }
        }
        .foregroundStyle(theme.textSecondary.opacity(0.16))
        .opacity(breathing && !reduceMotion ? 0.45 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { breathing = true }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("正在同步音乐库")
    }
}
