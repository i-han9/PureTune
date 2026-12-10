import SwiftUI
import PureTuneCore

struct TrackListView: View {
    @ObservedObject var vm: PlayerViewModel
    @State private var visibleTracks: [TrackItem] = []

    private var description: String {
        if case .playlist(let playlist) = vm.activeRoute { return playlist.description }
        return ""
    }

    var body: some View {
        GeometryReader { geometry in
            let columns = ShellTrackColumns(width: max(590, geometry.size.width - 48))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    hero
                    if vm.isSearchView && !vm.searchArtists.isEmpty { relatedArtists }
                    LazyVStack(spacing: 2, pinnedViews: [.sectionHeaders]) {
                        Section {
                            ForEach(visibleTracks.indices, id: \.self) { index in
                                ShellTrackRow(track: visibleTracks[index], number: index + 1, columns: columns, vm: vm) {
                                    let track = visibleTracks[index]
                                    let queue = visibleTracks
                                    Task { await vm.playTrack(track, inQueue: queue, sourceName: vm.viewTitle) }
                                }
                            }
                            if vm.isTrackListLoading {
                                ProgressView("正在加载曲目…").frame(maxWidth: .infinity).padding(36)
                            } else if visibleTracks.isEmpty {
                                ShellEmptyState(symbol: "music.note.list", title: vm.playlistFilterKeyword.isEmpty ? "这里还没有歌曲" : "没有匹配的歌曲",
                                                detail: vm.playlistFilterKeyword.isEmpty ? "试试其他歌单，或搜索喜欢的音乐" : "换一个歌名、歌手或专辑关键词")
                            }
                        } header: { tableHeader(columns) }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 42).padding(.bottom, 108)
            }
            .scrollIndicators(.hidden)
        }
        .id(routeIdentity)
        .onAppear(perform: updateVisibleTracks)
        .onChange(of: vm.allTracksInView) { _, _ in updateVisibleTracks() }
        .onChange(of: vm.playlistFilterKeyword) { _, _ in updateVisibleTracks() }
    }

    private func updateVisibleTracks() {
        // 仅在数据或筛选词变化时过滤，避免每次播放进度回调都扫描整张歌单。
        visibleTracks = vm.filteredTracksInView
    }

    private var routeIdentity: String {
        switch vm.activeRoute {
        case .playlist(let item): return "playlist:\(item.source.rawValue):\(item.id):\(item.externalId)"
        case .album(let item): return "album:\(item.source.rawValue):\(item.id):\(item.externalId)"
        case .search(let keyword): return "search:\(vm.activeSource.rawValue):\(keyword)"
        default: return "daily:\(vm.activeSource.rawValue)"
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 22) {
                if !vm.viewCoverUrl.isEmpty {
                    ShellArtwork(url: vm.viewCoverUrl, size: 132, vm: vm, radius: 18)
                        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text(vm.isSearchView ? "搜索结果" : "为音乐而相聚")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(vm.theme.accent)
                    Text(vm.viewTitle).font(.system(size: 28, weight: .bold)).tracking(-0.6).lineLimit(2)
                    Text(vm.viewSubtitle).font(.system(size: 12)).foregroundStyle(vm.theme.textSecondary).lineLimit(2)
                    if !description.isEmpty {
                        Text(description).font(.system(size: 11)).foregroundStyle(vm.theme.textSecondary).lineLimit(2).help(description)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 9) {
                ShellPillButton(title: "播放全部", symbol: "play.fill", theme: vm.theme, prominent: true) { vm.playAllInCurrentView() }
                    .disabled(vm.allTracksInView.isEmpty)
                ShellPillButton(title: "随机播放", symbol: "shuffle", theme: vm.theme) { vm.playAllInCurrentView(shuffle: true) }
                    .disabled(vm.allTracksInView.isEmpty)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(vm.theme.textSecondary)
                    TextField("在歌单内搜索...", text: $vm.playlistFilterKeyword)
                        .textFieldStyle(.plain).font(.system(size: 11)).accessibilityLabel("在歌单内搜索")
                    if !vm.playlistFilterKeyword.isEmpty {
                        Button { vm.playlistFilterKeyword = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("清空歌单筛选")
                    }
                }
                .padding(.horizontal, 10).frame(width: 210, height: 32)
                .background(vm.theme.surface, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var relatedArtists: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("相关艺人").font(.system(size: 17, weight: .semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(vm.searchArtists.enumerated()), id: \.offset) { _, artist in
                        Button {
                            vm.openArtist(id: artist.id, externalId: artist.externalId, name: artist.name, source: artist.source)
                        } label: {
                            HStack(spacing: 12) {
                                ShellArtwork(url: artist.avatarUrl, size: 50, vm: vm, radius: 25)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(artist.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text("艺人 · 进入主页").font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                                }
                            }
                            .frame(width: 204, alignment: .leading).padding(10)
                            .background(vm.theme.surface, in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(ShellPressStyle())
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    private func tableHeader(_ columns: ShellTrackColumns) -> some View {
        HStack(spacing: 12) {
            Text("#").frame(width: 28)
            Text("歌曲").frame(width: columns.title, alignment: .leading)
            Text("歌手").frame(width: columns.artist, alignment: .leading)
            Text("专辑").frame(width: columns.album, alignment: .leading)
            Image(systemName: "heart").frame(width: 26).accessibilityLabel("收藏")
            Text("时长").frame(width: 46, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium)).foregroundStyle(vm.theme.textSecondary)
        .padding(.horizontal, 10).frame(height: 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(vm.theme.shellMid.opacity(0.96))
    }
}

/// 六列共享同一尺寸计算，确保标题与懒加载行在窗口缩放时保持对齐。
struct ShellTrackColumns {
    let title: CGFloat
    let artist: CGFloat
    let album: CGFloat

    init(width: CGFloat) {
        let flexible = max(390, width - 180)
        title = flexible * 0.48
        artist = flexible * 0.25
        album = flexible * 0.27
    }
}

private struct ShellTrackRow: View {
    let track: TrackItem
    let number: Int
    let columns: ShellTrackColumns
    @ObservedObject var vm: PlayerViewModel
    var action: () -> Void
    @State private var hovered = false

    private var current: Bool { vm.currentTrack?.identity == track.identity }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                Group {
                    if current { ShellEqualizer(playing: vm.isPlaying && !vm.isLowPowerMode) }
                    else if hovered { Image(systemName: "play.fill").foregroundStyle(vm.theme.accent) }
                    else { Text("\(number)").foregroundStyle(vm.theme.textSecondary) }
                }
                .frame(width: 28, height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("播放 \(track.name)")
            Button(action: action) {
                HStack(spacing: 10) {
                    ShellArtwork(url: track.thumbCoverUrl, size: 38, vm: vm)
                    Text(track.name).font(.system(size: 12, weight: current ? .semibold : .medium)).lineLimit(1)
                        .foregroundStyle(current ? ThemeTokens.brandCrimson : vm.theme.textPrimary)
                    if track.fee == 1 {
                        Text("VIP").font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(ThemeTokens.brandCrimson, in: RoundedRectangle(cornerRadius: 3))
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: columns.title, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ShellArtistLinks(track: track, vm: vm).font(.system(size: 11))
                .frame(width: columns.artist, alignment: .leading).clipped()
            Button { vm.openAlbumForTrack(track) } label: {
                Text(track.album).font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(vm.theme.textSecondary).frame(width: columns.album, alignment: .leading)
            }.buttonStyle(.plain).help("查看专辑 \(track.album)").disabled(track.album.isEmpty)
            ShellIconButton(symbol: track.isLiked ? "heart.fill" : "heart", label: track.isLiked ? "取消喜欢" : "喜欢歌曲",
                            tint: track.isLiked ? ThemeTokens.brandCrimson : vm.theme.textSecondary, size: 26) { vm.toggleLike(track) }
            Text(track.durationText).font(.system(size: 11)).foregroundStyle(vm.theme.textSecondary)
                .frame(width: 46, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.horizontal, 10).frame(height: 54)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(current ? ThemeTokens.brandCrimson.opacity(0.075) : hovered ? vm.theme.hover : .clear,
                    in: RoundedRectangle(cornerRadius: 10))
        .onHover { hovered = $0 }
        .contextMenu {
            Button("播放", action: action)
            Button(track.isLiked ? "取消喜欢" : "喜欢歌曲") { vm.toggleLike(track) }
            Button("查看专辑") { vm.openAlbumForTrack(track) }
        }
    }
}
