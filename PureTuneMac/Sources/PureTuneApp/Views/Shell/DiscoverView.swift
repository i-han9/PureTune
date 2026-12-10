import SwiftUI
import PureTuneCore

struct DiscoverView: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(vm.todayChineseDateText).font(.system(size: 12, weight: .medium)).foregroundStyle(vm.theme.textSecondary)
                    Text(vm.greetingTitle).font(.system(size: 28, weight: .bold)).tracking(-0.7)
                }
                DailyRecommendationBanner(vm: vm)
                ShellPlaylistCarousel(title: "今日为你推荐", playlists: vm.discoverPlaylists, vm: vm)
                ShellPlaylistCarousel(title: "精选好歌单", playlists: vm.topFeaturedPlaylists, vm: vm,
                                      refresh: vm.refreshTopPlaylistsBatch)
                if vm.activeSource == .netease && !vm.topLists.isEmpty {
                    ShellPlaylistCarousel(title: "官方排行榜", playlists: vm.topLists, vm: vm)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("新歌速递").font(.system(size: 19, weight: .bold))
                    if vm.newSongs.isEmpty {
                        ShellEmptyState(symbol: "music.note", title: vm.isSidebarLoading ? "正在寻找好音乐" : "暂无新歌", detail: "切换音源或稍后再来看看")
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            ForEach(Array(vm.newSongs.enumerated()), id: \.offset) { _, track in
                                ShellCompactTrack(track: track, vm: vm) {
                                    Task { await vm.playTrack(track, inQueue: vm.newSongs, sourceName: "新歌速递") }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 42).padding(.horizontal, 24).padding(.bottom, 108)
        }
        .scrollIndicators(.hidden)
        .id(vm.activeSource)
    }
}

private struct DailyRecommendationBanner: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [vm.theme.dailyBannerBg1, vm.theme.dailyBannerBg2, vm.theme.dailyBannerBg3],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(vm.theme.dailyBannerOrb).frame(width: 260, height: 260)
                    .blur(radius: 35).offset(x: geometry.size.width / 2 - 60, y: -65)
                Text(vm.todaySlashWatermark).font(.system(size: 110, weight: .heavy, design: .rounded))
                    .italic().foregroundStyle(vm.theme.dailyBannerWatermark).offset(x: 12, y: 18)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("每天 6:00 更新").font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(vm.theme.surface, in: Capsule())
                        Button { vm.openDailyRecommend() } label: {
                            Text("每日推荐").font(.system(size: 26, weight: .bold)).tracking(-0.5)
                        }.buttonStyle(.plain)
                        Text(artistSummary).font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary).lineLimit(1)
                        ShellPillButton(title: "播放", symbol: "play.fill", theme: vm.theme, prominent: true) {
                            vm.openDailyRecommend(autoPlayFirst: true)
                        }
                    }
                    .frame(width: geometry.size.width < 700 ? 180 : 220, alignment: .leading)
                    VStack(alignment: .leading, spacing: 15) {
                        ForEach(Array(vm.dailyPreviewSongs.prefix(3).enumerated()), id: \.offset) { index, track in
                            Button {
                                Task { await vm.playTrack(track, inQueue: vm.dailyPreviewSongs, sourceName: "每日推荐") }
                            } label: {
                                HStack(spacing: 9) {
                                    Text(String(format: "%02d", index + 1)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                        .foregroundStyle(vm.theme.textSecondary)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                        Text(track.artists).font(.system(size: 9)).foregroundStyle(vm.theme.textSecondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ZStack {
                        ShellArtwork(url: vm.dailyPreviewSongs.dropFirst().first?.coverUrl ?? "", size: 106, vm: vm, radius: 15)
                            .rotationEffect(.degrees(12)).offset(x: 15, y: -6).opacity(0.65)
                        ShellArtwork(url: vm.dailyPreviewSongs.first?.coverUrl ?? "", size: 112, vm: vm, radius: 15)
                            .rotationEffect(.degrees(-9)).offset(x: -8, y: 8)
                            .shadow(color: .black.opacity(0.16), radius: 12, y: 8)
                    }
                    .frame(width: 136)
                }
                .padding(.horizontal, 24)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .frame(height: 174)
    }

    private var artistSummary: String {
        let names = vm.dailyPreviewSongs.prefix(3).map(\.artists).filter { !$0.isEmpty }
        return names.isEmpty ? "让好音乐，成为今天的灵感" : names.joined(separator: "、") + "，为你而来"
    }
}

struct ShellPlaylistCarousel: View {
    let title: String
    let playlists: [PlaylistItem]
    @ObservedObject var vm: PlayerViewModel
    var refresh: (() -> Void)? = nil
    @State private var scrollID: Int? = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 19, weight: .bold))
                Spacer()
                if let refresh {
                    Button(action: refresh) { Label("换一批", systemImage: "arrow.clockwise").font(.system(size: 11)) }
                        .buttonStyle(.plain).foregroundStyle(vm.theme.textSecondary).padding(.trailing, 8)
                }
                ShellIconButton(symbol: "chevron.left", label: "\(title)：上一页", tint: vm.theme.textSecondary, size: 26) { page(-1) }
                    .background(vm.theme.surface, in: Circle()).disabled((scrollID ?? 0) <= 0)
                ShellIconButton(symbol: "chevron.right", label: "\(title)：下一页", tint: vm.theme.textSecondary, size: 26) { page(1) }
                    .background(vm.theme.surface, in: Circle()).disabled(playlists.isEmpty || (scrollID ?? 0) >= playlists.count - 1)
            }
            if playlists.isEmpty {
                ShellEmptyState(symbol: "square.stack", title: vm.isSidebarLoading ? "推荐正在路上" : "暂无推荐歌单")
                    .frame(height: 180)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(Array(playlists.enumerated()), id: \.offset) { index, playlist in
                            ShellPlaylistCard(playlist: playlist, vm: vm).id(index)
                        }
                    }
                    .scrollTargetLayout().padding(.vertical, 6).padding(.horizontal, 3)
                }
                .scrollPosition(id: $scrollID, anchor: .leading)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .frame(height: 224)
                .onChange(of: playlists) { _, _ in scrollID = 0 }
            }
        }
    }

    private func page(_ direction: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            scrollID = min(max(0, playlists.count - 1), max(0, (scrollID ?? 0) + direction * 3))
        }
    }
}

private struct ShellPlaylistCard: View {
    let playlist: PlaylistItem
    let vm: PlayerViewModel
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { vm.openPlaylist(playlist) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ShellArtwork(url: playlist.coverUrl, size: 162, vm: vm, radius: 20)
                    .overlay(alignment: .topTrailing) {
                        if !playlist.playCountText.isEmpty {
                            Label(playlist.playCountText, systemImage: "headphones")
                                .font(.system(size: 9, weight: .medium)).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .background(.black.opacity(0.38), in: Capsule()).padding(9)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(hovered ? vm.theme.accent.opacity(0.7) : vm.theme.border, lineWidth: 1))
                    .scaleEffect(hovered && !reduceMotion ? 1.03 : 1)
                    .shadow(color: .black.opacity(hovered ? 0.14 : 0), radius: 9, y: 4)
                Text(playlist.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                    .frame(height: 36, alignment: .topLeading)
            }
            .frame(width: 162, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(ShellPressStyle()).onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.18), value: hovered)
    }
}
