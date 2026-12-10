import SwiftUI
import PureTuneCore

#if DEBUG
/// 独立预览使用临时数据目录和内存样例，不请求账号接口，也不覆盖用户设置。
@MainActor
enum ShellPreviewData {
    static func makeViewModel(theme: ThemePresetKey = .rosePaper, trackCount: Int = 24) -> PlayerViewModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PureTune-ShellPreview-\(UUID().uuidString)")
        let vm = PlayerViewModel(paths: AppPaths(rootDirectory: root))
        vm.settings.themePreset = theme.rawValue
        vm.neteaseUser = UserProfile(userId: 1, nickname: "音乐探索者", vipType: 1)
        let names = ["日光倾城", "在每一个清晨", "The Way You Feel Tonight", "穿过城市的风", "此刻，万物生长", "月色与海"]
        let artists = ["陈粒 / 房东的猫", "落日飞车", "Laufey / Norah Jones", "许巍", "窦靖童", "陈绮贞"]
        let tracks = (0..<trackCount).map { index -> TrackItem in
            var track = TrackItem(id: Int64(index + 1), name: names[index % names.count], artists: artists[index % artists.count],
                                  album: "让音乐陪伴此刻", durationMs: Int64(185000 + index * 1300), fee: index % 3 == 0 ? 1 : 0)
            track.index = index + 1
            track.primaryArtistId = Int64(index + 1)
            track.albumId = 100
            track.isLiked = index % 4 == 0
            return track
        }
        vm.allTracksInView = tracks
        vm.newSongs = Array(tracks.prefix(8))
        vm.dailyPreviewSongs = Array(tracks.prefix(3))
        vm.queue = Array(tracks.prefix(12))
        vm.currentTrack = tracks.first
        vm.duration = 240
        vm.position = 86
        vm.viewTitle = "把日子过成一首温柔的歌"
        vm.viewSubtitle = "PureTune 编辑部 · \(trackCount) 首歌曲"
        let playlistNames = ["今天也要好好生活", "华语经典 · 时光里的回声", "A Little Jazz for Your Day", "独处时刻，留一点安静", "通勤路上的小宇宙", "在山野之间自由呼吸"]
        vm.discoverPlaylists = playlistNames.enumerated().map { index, name in
            var playlist = PlaylistItem(id: Int64(index + 1), name: name, playCount: Int64(120000 + index * 35000))
            playlist.trackCount = 48
            playlist.creatorName = "PureTune 编辑部"
            return playlist
        }
        vm.topFeaturedPlaylists = vm.discoverPlaylists.reversed()
        vm.topLists = Array(vm.discoverPlaylists.prefix(4))
        vm.createdPlaylists = Array(vm.discoverPlaylists.prefix(2))
        vm.collectedPlaylists = Array(vm.discoverPlaylists.suffix(2))
        vm.artistName = "音乐探索者"
        vm.artistBrief = "在旋律与日常之间，寻找属于自己的声音。"
        vm.artistFullBio = String(repeating: "音乐让那些没有说出口的故事，拥有了自己的形状。\n\n", count: 12)
        vm.artistHotSongs = Array(tracks.prefix(9))
        vm.artistAlbums = (0..<6).map { index in
            var album = AlbumItem()
            album.id = Int64(index + 100)
            album.name = playlistNames[index]
            album.artistName = vm.artistName
            album.size = 12
            album.publishTimeMs = 1730000000000 + Int64(index) * 86400000
            return album
        }
        vm.collectedAlbums = Array(vm.artistAlbums.prefix(2))
        return vm
    }
}

struct MainShellPreviews: PreviewProvider {
    static var previews: some View {
        ForEach(ThemePresetKey.allCases) { theme in
            ShellPreviewHost(theme: theme).previewDisplayName(theme.displayTitle)
        }
    }
}

private struct ShellPreviewHost: View {
    @StateObject private var vm: PlayerViewModel

    init(theme: ThemePresetKey) {
        _vm = StateObject(wrappedValue: ShellPreviewData.makeViewModel(theme: theme))
    }

    var body: some View { MainShellView(vm: vm).frame(width: 1180, height: 820) }
}
#endif
