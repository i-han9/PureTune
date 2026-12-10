import SwiftUI
import PureTuneCore

struct ArtistProfileView: View {
    @ObservedObject var vm: PlayerViewModel

    private var latestAlbum: AlbumItem? { vm.artistAlbums.max { $0.publishTimeMs < $1.publishTimeMs } }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 28) {
                header
                if let album = latestAlbum { latestRelease(album) }
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("热门歌曲排行").font(.system(size: 19, weight: .bold))
                        Spacer()
                        Text("TOP 09").font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(vm.theme.textSecondary)
                    }
                    if vm.artistHotSongs.isEmpty {
                        ShellEmptyState(symbol: "music.mic", title: "暂无热门歌曲", detail: "歌手资料会在加载完成后显示")
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(Array(vm.artistHotSongs.prefix(9).enumerated()), id: \.offset) { index, track in
                                ShellCompactTrack(track: track, vm: vm, rank: index + 1) { play(track) }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 16) {
                    Text("代表专辑").font(.system(size: 19, weight: .bold))
                    if vm.artistAlbums.isEmpty {
                        ShellEmptyState(symbol: "square.stack", title: "暂无专辑")
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 146, maximum: 190), spacing: 18)], alignment: .leading, spacing: 22) {
                            ForEach(Array(vm.artistAlbums.enumerated()), id: \.offset) { _, album in
                                ShellAlbumCard(album: album, vm: vm)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 42).padding(.bottom, 108)
        }
        .scrollIndicators(.hidden)
        .id("\(vm.currentArtistId):\(vm.currentArtistExternalId):\(vm.artistName)")
    }

    private var header: some View {
        VStack(spacing: 14) {
            ShellArtwork(url: vm.artistAvatarUrl, size: 140, vm: vm, radius: 70)
                .overlay(Circle().strokeBorder(vm.theme.border))
                .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
            Text(vm.artistName).font(.system(size: 28, weight: .bold)).tracking(-0.5)
            if !vm.artistBrief.isEmpty {
                Text(vm.artistBrief).font(.system(size: 11)).foregroundStyle(vm.theme.textSecondary)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 480)
            }
            HStack(spacing: 20) {
                ShellIconButton(symbol: "info", label: "查看完整传记", tint: vm.theme.textPrimary, size: 36) { vm.isArtistBioOpen = true }
                    .background(vm.theme.surface, in: Circle())
                ShellIconButton(symbol: "play.fill", label: "播放热门歌曲", tint: .white, size: 50) {
                    if let track = vm.artistHotSongs.first { play(track) }
                }
                .background(vm.theme.accent, in: Circle()).disabled(vm.artistHotSongs.isEmpty)
                ShellIconButton(symbol: vm.artistIsFollowed ? "star.fill" : "star", label: vm.artistIsFollowed ? "取消关注歌手" : "关注歌手",
                                tint: vm.artistIsFollowed ? vm.theme.accent : vm.theme.textPrimary, size: 36,
                                action: vm.toggleFollowCurrentArtist)
                    .background(vm.theme.surface, in: Circle())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func latestRelease(_ album: AlbumItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("最新发行").font(.system(size: 19, weight: .bold))
            Button { vm.openAlbum(album) } label: {
                HStack(spacing: 18) {
                    ShellArtwork(url: album.coverUrl, size: 92, vm: vm, radius: 14)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(album.dateText).font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
                        Text(album.name).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                        Text("专辑 · \(album.size) 首歌曲").font(.system(size: 11)).foregroundStyle(vm.theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(vm.theme.accent).padding(12)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(vm.theme.surface, in: RoundedRectangle(cornerRadius: 20))
            }.buttonStyle(ShellPressStyle())
        }
    }

    private func play(_ track: TrackItem) {
        Task { await vm.playTrack(track, inQueue: vm.artistHotSongs, sourceName: "\(vm.artistName) · 热门歌曲") }
    }
}

private struct ShellAlbumCard: View {
    let album: AlbumItem
    let vm: PlayerViewModel

    var body: some View {
        Button { vm.openAlbum(album) } label: {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geometry in
                    ShellArtwork(url: album.coverUrl, size: geometry.size.width, vm: vm, radius: 18)
                }.aspectRatio(1, contentMode: .fit)
                Text(album.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                Text(album.yearText).font(.system(size: 10)).foregroundStyle(vm.theme.textSecondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(ShellPressStyle())
    }
}
