import SwiftUI
import AppKit
import Darwin
import PureTuneCore

public enum MainRoute: Equatable {
    case discover
    case dailyRecommend
    case playlist(PlaylistItem)
    case album(AlbumItem)
    case search(String)
    case artist
}

public enum QQLoginChannel: String, CaseIterable, Identifiable {
    case qq = "QQ 扫码"
    case wechat = "微信扫码"
    public var id: String { rawValue }
}

/// PureTune macOS 全局主状态机（统一编排网易云/QQ 双音源、0ms 预热音频引擎、6 套主题、系统媒体中心与穿透桌面歌词）
@MainActor
public final class PlayerViewModel: ObservableObject {
    public let paths: AppPaths
    public let settingsService: AppSettingsService
    public let cacheService: LocalCacheService
    public let imageCache: ImageCacheService
    public let netease: NeteaseApiClient
    public let qq: QQMusicApiClient
    public let audioEngine: GaplessAudioEngine
    public let nowPlaying: NowPlayingService
    public let lowPowerMonitor: LowPowerMonitor

    // MARK: - 外观与设置
    @Published public var settings: AppSettings
    @Published public var coverPalette: AmbientPalette = AmbientPalette()
    public var theme: ThemeTokens {
        ThemeTokens.resolve(preset: settings.themePreset, coverPalette: coverPalette)
    }

    // MARK: - 导航与音源
    @Published public var activeSource: MusicSource = .netease
    @Published public var activeRoute: MainRoute = .discover
    private var navHistory: [() -> Void] = []
    @Published public private(set) var canGoBack: Bool = false

    // MARK: - 双平台账号状态
    @Published public var neteaseUser: UserProfile = UserProfile()
    @Published public var qqLoggedIn: Bool = false
    @Published public var qqNickname: String = ""
    @Published public var qqAvatarUrl: String = ""
    @Published public var qqIsVip: Bool = false
    @Published public var qqVipLabel: String = ""

    // MARK: - 侧边栏与探索页数据
    @Published public var createdPlaylists: [PlaylistItem] = []
    @Published public var collectedPlaylists: [PlaylistItem] = []
    @Published public var collectedAlbums: [AlbumItem] = []
    @Published public var isSidebarLoading: Bool = false
    @Published public var isSidebarCollapsed: Bool = false
    @Published public private(set) var sidebarSearchFocusRequest: Int = 0

    public func toggleSidebar() {
        isSidebarCollapsed.toggle()
        if isSidebarCollapsed { isSearchSuggestVisible = false }
    }

    public func focusSidebarSearch() {
        isSidebarCollapsed = false
        sidebarSearchFocusRequest += 1
    }

    @Published public var discoverPlaylists: [PlaylistItem] = []
    @Published public var topFeaturedPlaylists: [PlaylistItem] = []
    @Published public var topLists: [PlaylistItem] = []
    @Published public var newSongs: [TrackItem] = []
    @Published public var dailyPreviewSongs: [TrackItem] = []
    private var topPlaylistOffset: Int = 0

    // MARK: - 曲目列表与搜索状态
    @Published public var viewTitle: String = ""
    @Published public var viewSubtitle: String = ""
    @Published public var viewCoverUrl: String = ""
    @Published public var isSearchView: Bool = false
    @Published public var searchArtists: [ArtistSuggestion] = []
    @Published public var allTracksInView: [TrackItem] = []
    @Published public var playlistFilterKeyword: String = ""
    @Published public var isTrackListLoading: Bool = false

    @Published public var searchText: String = ""
    @Published public var searchSuggestions: SearchSuggestResult = SearchSuggestResult()
    @Published public var isSearchSuggestVisible: Bool = false
    private var suggestTask: Task<Void, Never>?

    // MARK: - 歌手主页状态
    @Published public var currentArtistId: Int64 = 0
    @Published public var currentArtistExternalId: String = ""
    @Published public var artistName: String = ""
    @Published public var artistAvatarUrl: String = ""
    @Published public var artistBrief: String = ""
    @Published public var artistFullBio: String = ""
    @Published public var artistIsFollowed: Bool = false
    @Published public var artistHotSongs: [TrackItem] = []
    @Published public var artistAlbums: [AlbumItem] = []
    @Published public var isArtistBioOpen: Bool = false

    // MARK: - 播放、队列与双语歌词状态
    @Published public var currentTrack: TrackItem?
    @Published public var currentCoverImage: NSImage?
    @Published public var queue: [TrackItem] = []
    @Published public var queueSourceName: String = "默认队列"
    @Published public var isPlaying: Bool = false
    @Published public var playMode: PlayMode = .sequential
    @Published public var position: TimeInterval = 0
    @Published public var duration: TimeInterval = 0
    @Published public var volume: Double = 0.75 {
        didSet {
            let clamped = min(1.0, max(0.0, volume))
            if abs(volume - clamped) > 0.0001 { volume = clamped }
            audioEngine.volume = clamped
            if clamped > 0.001 && isMuted { isMuted = false }
        }
    }
    @Published public var isMuted: Bool = false {
        didSet { audioEngine.isMuted = isMuted }
    }
    @Published public var audioPeakLevel: Double = 0.0
    @Published public var actualQuality: AudioQuality = .exHigh
    public var actualQualityBadge: String {
        actualQuality.badgeText(for: currentTrack?.source ?? activeSource)
    }

    @Published public var lyrics: [LyricLine] = []
    @Published public var activeLyricIndex: Int = -1
    @Published public var lyricsOffsetSeconds: Double = 0.0
    private var perTrackLyricsOffsets: [String: Double] = [:]
    public var hasLyricsTranslation: Bool {
        lyrics.contains(where: \.hasTranslation)
    }

    private var likedNeteaseIds: Set<Int64> = []
    private var likedQQMids: Set<String> = []
    private var roamingRadarPage: Int = 1
    private var isRoamingMode: Bool = false

    // MARK: - 浮层、扫码与桌面特权状态
    @Published public var isLyricsOpen: Bool = false
    @Published public var isCoverFocusMode: Bool = false
    @Published public var isQueueOpen: Bool = false
    @Published public var isSettingsOpen: Bool = false

    @Published public var isLoginModalOpen: Bool = false
    @Published public var loginTargetSource: MusicSource = .netease
    @Published public var qqLoginChannel: QQLoginChannel = .qq
    @Published public var qrCodeImage: NSImage?
    @Published public var qrStatusText: String = "正在生成二维码..."
    @Published public var isQrExpired: Bool = false
    private var qrPollingTask: Task<Void, Never>?
    private var playbackRequestGeneration = 0

    @Published public var isDesktopLyricsOpen: Bool = false
    @Published public var isLowPowerMode: Bool = false
    @Published public var processMemoryMB: Double = 24.0
    @Published public var diskCacheSummary: String = "计算中..."
    @Published public var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    public var onDesktopLyricsStateChanged: (() -> Void)?
    public var onMenuBarStateChanged: (() -> Void)?
    public var onRestoreMainWindow: (() -> Void)?

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        self.settingsService = AppSettingsService(paths: paths)
        self.cacheService = LocalCacheService(paths: paths)
        self.imageCache = ImageCacheService(paths: paths)
        self.netease = NeteaseApiClient(paths: paths)
        self.qq = QQMusicApiClient(paths: paths)
        self.audioEngine = GaplessAudioEngine(paths: paths)
        self.nowPlaying = NowPlayingService()
        self.lowPowerMonitor = LowPowerMonitor(imageCache: self.imageCache)

        var loaded = self.settingsService.load()
        loaded.themePreset = ThemePresetKey.normalize(loaded.themePreset).rawValue
        self.settings = loaded
        self.actualQuality = loaded.quality

        self.audioEngine.pauseFadeMs = loaded.pauseFadeMs
        self.audioEngine.quality = loaded.quality
        self.bindAudioAndSystemEvents()
        self.restoreInstantStartupCache()
    }

    public var filteredTracksInView: [TrackItem] {
        let kw = playlistFilterKeyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !kw.isEmpty else { return allTracksInView }
        return allTracksInView.filter {
            $0.name.lowercased().contains(kw) ||
            $0.artists.lowercased().contains(kw) ||
            $0.album.lowercased().contains(kw)
        }
    }

    public var currentSourceNickname: String {
        if activeSource == .netease {
            return neteaseUser.isLoggedIn ? neteaseUser.nickname : "未登录"
        } else {
            return qqLoggedIn ? (qqNickname.isEmpty ? "QQ 音乐用户" : qqNickname) : "未登录"
        }
    }

    public var currentSourceAvatarUrl: String {
        activeSource == .netease ? neteaseUser.avatarUrl : qqAvatarUrl
    }

    public var currentSourceStatusSubtitle: String {
        if activeSource == .netease {
            if neteaseUser.isLoggedIn {
                return neteaseUser.vipType > 0 ? "黑胶 VIP · 已登录" : "网易云 · 已登录"
            }
            return "点击扫码登录网易云"
        } else {
            if qqLoggedIn {
                return qqIsVip ? "\(qqVipLabel.isEmpty ? "绿钻 VIP" : qqVipLabel) · 已登录" : "QQ 音乐 · 已登录"
            }
            return "点击扫码登录 QQ 音乐"
        }
    }

    public var greetingTitle: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let prefix: String
        switch hour {
        case 0..<6: prefix = "夜深了"
        case 6..<11: prefix = "早上好"
        case 11..<14: prefix = "中午好"
        case 14..<18: prefix = "下午好"
        default: prefix = "晚上好"
        }
        let name: String
        if activeSource == .netease && neteaseUser.isLoggedIn && !neteaseUser.nickname.isEmpty {
            name = neteaseUser.nickname
        } else if activeSource == .qq && qqLoggedIn && !qqNickname.isEmpty {
            name = qqNickname
        } else {
            name = "音乐探索者"
        }
        return "\(prefix)，\(name)"
    }

    public var todayChineseDateText: String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 EEEE"
        return fmt.string(from: Date())
    }

    public var todaySlashWatermark: String {
        let cal = Calendar.current
        let m = cal.component(.month, from: Date())
        let d = cal.component(.day, from: Date())
        return "\(m)/\(d)"
    }

    // MARK: - 生命周期与启动加载
    public func bootstrap() async {
        refreshDiagnostics()
        await syncAccountProfiles()
        await loadAllForActiveSource()
    }

    private func restoreInstantStartupCache() {
        guard let cached = cacheService.load() else { return }
        if let u = cached.user { self.neteaseUser = u }
        self.createdPlaylists = cached.userPlaylists.filter(\.isMine)
        self.collectedPlaylists = cached.userPlaylists.filter { !$0.isMine }
        self.discoverPlaylists = cached.discoverPlaylists
        self.topLists = cached.topLists
        self.newSongs = cached.newSongs
        self.likedNeteaseIds = Set(cached.likedSongIds)
        if !cached.lastQueue.isEmpty, let last = cached.lastPlayedTrack {
            self.queue = cached.lastQueue
            self.currentTrack = last
            self.queueSourceName = cached.lastQueueSourceName.isEmpty ? "上次播放" : cached.lastQueueSourceName
            self.duration = Double(last.durationMs) / 1000.0
            Task { await refreshArtworkAndLyrics(for: last) }
        }
    }

    private func saveStartupSnapshot() {
        var snap = StartupCacheData()
        snap.user = neteaseUser
        snap.userPlaylists = createdPlaylists + collectedPlaylists
        snap.discoverPlaylists = discoverPlaylists
        snap.topLists = topLists
        snap.newSongs = newSongs
        snap.likedSongIds = Array(likedNeteaseIds)
        snap.lastPlayedTrack = currentTrack
        if !queue.isEmpty {
            if let cur = currentTrack, let idx = queue.firstIndex(where: { $0.identity == cur.identity }) {
                let start = max(0, idx - 15)
                let end = min(queue.count, start + 50)
                snap.lastQueue = Array(queue[start..<end])
            } else {
                snap.lastQueue = Array(queue.prefix(50))
            }
        }
        snap.lastQueueSourceName = queueSourceName
        try? cacheService.save(snap)
    }

    // MARK: - 事件绑定
    private func bindAudioAndSystemEvents() {
        let ne = netease
        let qqc = qq
        audioEngine.downloadFallback = { track, url in
            if track.source == .qq {
                return try await qqc.downloadAudioToTempFile(url: url.absoluteString, songId: track.id)
            } else {
                return try await ne.downloadAudioToTempFile(url: url.absoluteString, songId: track.id)
            }
        }

        audioEngine.onPlayStateChanged = { [weak self] playing in
            guard let self else { return }
            self.isPlaying = playing
            self.syncQueuePlayingFlags()
            self.nowPlaying.updateProgress(position: self.position, isPlaying: playing)
            self.onMenuBarStateChanged?()
        }

        audioEngine.onPositionUpdated = { [weak self] pos, dur in
            guard let self else { return }
            self.position = pos
            if dur > 0 { self.duration = dur }
            self.updateActiveLyric(at: pos)
            self.nowPlaying.updateProgress(position: pos, isPlaying: self.isPlaying)
        }

        audioEngine.onPeakUpdated = { [weak self] peak in
            self?.audioPeakLevel = peak
        }

        audioEngine.onTrackChanged = { [weak self] track in
            guard let self else { return }
            self.currentTrack = self.decoratedLikeFlag(track)
            self.syncQueuePlayingFlags()
            self.saveStartupSnapshot()
            self.onMenuBarStateChanged?()
            Task { await self.refreshArtworkAndLyrics(for: track) }
        }

        audioEngine.onTrackFinished = { [weak self] track, seconds in
            guard let self else { return }
            if track.source == .netease && seconds >= 10 {
                let neClient = self.netease
                Task { _ = try? await neClient.scrobbleTrack(songId: track.id, sourceId: track.albumId, playedSeconds: seconds) }
            }
        }

        audioEngine.onRequestNextPrefetch = { [weak self] nextTrack in
            guard let self else { return }
            Task {
                await self.prefetchNextTrack(nextTrack)
                if self.isRoamingMode && self.audioEngine.remainingCount <= 2 {
                    await self.appendMoreRoamingTracks()
                }
            }
        }

        audioEngine.onRequestPlayTrack = { [weak self] nextTrack in
            guard let self else { return }
            Task { await self.playTrack(nextTrack, inQueue: nil, sourceName: nil) }
        }

        audioEngine.onPlaybackError = { [weak self] err in
            self?.showToast("播放异常：\(err.localizedDescription)")
        }

        nowPlaying.onPlay = { [weak self] in self?.audioEngine.resume() }
        nowPlaying.onPause = { [weak self] in self?.audioEngine.pause() }
        nowPlaying.onTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        nowPlaying.onPrevious = { [weak self] in self?.playPrevious() }
        nowPlaying.onNext = { [weak self] in self?.playNext() }
        nowPlaying.onSeek = { [weak self] sec in self?.seek(to: sec) }

        lowPowerMonitor.onChange = { [weak self] low in
            guard let self else { return }
            self.isLowPowerMode = low
            self.audioEngine.setBackgroundMode(low, keepLyricTicks: self.isDesktopLyricsOpen)
        }
    }

    // MARK: - 导航历史
    private func pushHistory() {
        let savedRoute = activeRoute
        let savedTitle = viewTitle
        let savedSub = viewSubtitle
        let savedCover = viewCoverUrl
        let savedTracks = allTracksInView
        let savedSearch = isSearchView
        let savedSearchArtists = searchArtists
        navHistory.append { [weak self] in
            guard let self else { return }
            self.activeRoute = savedRoute
            self.viewTitle = savedTitle
            self.viewSubtitle = savedSub
            self.viewCoverUrl = savedCover
            self.allTracksInView = savedTracks
            self.isSearchView = savedSearch
            self.searchArtists = savedSearchArtists
            self.playlistFilterKeyword = ""
        }
        if navHistory.count > 25 { navHistory.removeFirst() }
        canGoBack = !navHistory.isEmpty
    }

    public func navigateBack() {
        guard let pop = navHistory.popLast() else { return }
        pop()
        canGoBack = !navHistory.isEmpty
    }

    public func navigateToDiscover() {
        guard activeRoute != .discover else { return }
        pushHistory()
        activeRoute = .discover
    }

    // MARK: - 音源切换与账号同步
    public func syncAccountProfiles() async {
        if let profile = try? await netease.refreshUserProfile() {
            neteaseUser = profile
            if profile.isLoggedIn, let liked = try? await netease.getLikedSongIds(userId: profile.userId) {
                likedNeteaseIds = liked
            }
        }
        let hasQQ = await qq.hasCookie
        qqLoggedIn = hasQQ
        if hasQQ {
            _ = try? await qq.loadProfile()
            qqNickname = await qq.nickname
            qqAvatarUrl = await qq.avatarUrl
            qqIsVip = await qq.isVip
            qqVipLabel = await qq.vipLabel
        }
    }

    public func switchSource(_ target: MusicSource) {
        guard target != activeSource else { return }
        if target == .qq && !qqLoggedIn {
            openLoginModal(for: .qq)
            return
        }
        activeSource = target
        actualQuality = target == .netease ? settings.quality : settings.qqQuality
        audioEngine.quality = actualQuality
        navHistory.removeAll()
        canGoBack = false
        activeRoute = .discover
        isSearchSuggestVisible = false
        Task { await loadAllForActiveSource() }
    }

    public func loadAllForActiveSource() async {
        isSidebarLoading = true
        defer { isSidebarLoading = false }

        if activeSource == .netease {
            try? await netease.ensureGuestCookie()
            async let pDiscover = (try? await netease.getPersonalizedPlaylists(limit: 12)) ?? []
            async let pTop = (try? await netease.getTopPlaylists(limit: 12, offset: topPlaylistOffset)) ?? []
            async let pCharts = (try? await netease.getTopLists(limit: 10)) ?? []
            async let pNew = (try? await netease.getPersonalizedNewSongs(limit: 12)) ?? []
            async let pDaily = neteaseUser.isLoggedIn ? ((try? await netease.getDailyRecommendSongs()) ?? []) : []

            let (disc, topF, charts, news, daily) = await (pDiscover, pTop, pCharts, pNew, pDaily)
            discoverPlaylists = disc
            topFeaturedPlaylists = topF
            topLists = charts
            newSongs = news.map(decoratedLikeFlag)
            dailyPreviewSongs = (daily.isEmpty ? news : daily).map(decoratedLikeFlag)

            if neteaseUser.isLoggedIn {
                let pls = (try? await netease.getUserPlaylists(userId: neteaseUser.userId)) ?? []
                createdPlaylists = pls.filter(\.isMine)
                collectedPlaylists = pls.filter { !$0.isMine }
                collectedAlbums = (try? await netease.getCollectedAlbums(limit: 50)) ?? []
            } else {
                createdPlaylists = []
                collectedPlaylists = []
                collectedAlbums = []
            }
            saveStartupSnapshot()
        } else {
            async let qRec = (try? await qq.getRecommendPlaylists(size: 12, from: 0)) ?? []
            async let qTop = (try? await qq.getRecommendPlaylists(size: 12, from: 12 + topPlaylistOffset)) ?? []
            async let qNew = (try? await qq.getNewSongs(type: 5)) ?? []
            async let qDaily = qqLoggedIn ? ((try? await qq.getDailyRecommend()) ?? []) : []

            let (rec, topF, news, daily) = await (qRec, qTop, qNew, qDaily)
            discoverPlaylists = rec
            topFeaturedPlaylists = topF
            topLists = []
            newSongs = Array(news.prefix(12)).map(decoratedLikeFlag)
            dailyPreviewSongs = (daily.isEmpty ? Array(news.prefix(30)) : daily).map(decoratedLikeFlag)

            if qqLoggedIn {
                let pls = (try? await qq.getUserPlaylists()) ?? []
                createdPlaylists = pls.filter(\.isMine)
                collectedPlaylists = pls.filter { !$0.isMine }
                collectedAlbums = (try? await qq.getCollectedAlbums(limit: 50)) ?? []
                if let likedPl = pls.first(where: { $0.externalId == "liked" }),
                   let likedSongs = try? await qq.getPlaylistSongs(externalId: "liked", dirId: likedPl.externalKind) {
                    likedQQMids = Set(likedSongs.map(\.externalId))
                }
            } else {
                createdPlaylists = []
                collectedPlaylists = []
                collectedAlbums = []
            }
        }
    }

    public func refreshTopPlaylistsBatch() {
        topPlaylistOffset = (topPlaylistOffset + 12) % 96
        Task {
            if activeSource == .netease {
                if let next = try? await netease.getTopPlaylists(limit: 12, offset: topPlaylistOffset), !next.isEmpty {
                    topFeaturedPlaylists = next
                }
            } else {
                if let next = try? await qq.getRecommendPlaylists(size: 12, from: 12 + topPlaylistOffset), !next.isEmpty {
                    topFeaturedPlaylists = next
                }
            }
        }
    }

    // MARK: - 列表页、每日推荐、漫游、搜索、歌手与专辑
    public func openDailyRecommend(autoPlayFirst: Bool = false) {
        if activeSource == .netease && !neteaseUser.isLoggedIn {
            openLoginModal(for: .netease)
            return
        }
        pushHistory()
        activeRoute = .dailyRecommend
        isSearchView = false
        playlistFilterKeyword = ""
        viewTitle = "每日推荐"
        viewSubtitle = "根据你的音乐口味，每天 6:00 更新"
        viewCoverUrl = dailyPreviewSongs.first?.coverUrl ?? ""
        isTrackListLoading = true

        Task {
            var list: [TrackItem] = []
            if activeSource == .netease {
                list = (try? await netease.getDailyRecommendSongs()) ?? dailyPreviewSongs
            } else {
                list = (try? await qq.getDailyRecommend()) ?? []
                if list.isEmpty {
                    list = (try? await qq.getChartSongs(topId: 26, offset: 0, num: 50)) ?? dailyPreviewSongs
                }
            }
            allTracksInView = list.enumerated().map { idx, item in
                var t = decoratedLikeFlag(item)
                t.index = idx + 1
                return t
            }
            viewCoverUrl = allTracksInView.first?.coverUrl ?? viewCoverUrl
            isTrackListLoading = false
            if autoPlayFirst, let first = allTracksInView.first {
                await playTrack(first, inQueue: allTracksInView, sourceName: "每日推荐")
            }
        }
    }

    public func startPersonalRoaming() {
        isRoamingMode = true
        roamingRadarPage = 1
        isLyricsOpen = true
        Task {
            let tracks: [TrackItem]
            if activeSource == .netease {
                tracks = (try? await netease.getPersonalFm()) ?? newSongs
            } else {
                tracks = (try? await qq.getRadarSongs(page: roamingRadarPage)) ?? newSongs
            }
            let decorated = tracks.map(decoratedLikeFlag)
            guard let first = decorated.first else {
                showToast("暂无可用漫游曲目")
                return
            }
            await playTrack(first, inQueue: decorated, sourceName: "歌曲漫游")
        }
    }

    private func appendMoreRoamingTracks() async {
        roamingRadarPage += 1
        let more: [TrackItem]
        if activeSource == .netease {
            more = (try? await netease.getPersonalFm()) ?? []
        } else {
            more = (try? await qq.getRadarSongs(page: roamingRadarPage)) ?? []
        }
        let decorated = more.map(decoratedLikeFlag)
        guard !decorated.isEmpty else { return }
        audioEngine.appendToQueue(decorated)
        queue = audioEngine.queue
    }

    public func openPlaylist(_ playlist: PlaylistItem) {
        pushHistory()
        activeRoute = .playlist(playlist)
        isSearchView = false
        playlistFilterKeyword = ""
        viewTitle = playlist.name
        viewSubtitle = playlist.creatorName.isEmpty ? "\(playlist.trackCount) 首歌曲" : "\(playlist.creatorName) · \(playlist.trackCount) 首"
        viewCoverUrl = playlist.coverUrl

        let cacheKey = "\(playlist.source.rawValue)_\(playlist.externalId.isEmpty ? String(playlist.id) : playlist.externalId)"
        if let cached = cacheService.loadPlaylistTracks(cacheKey: cacheKey), !cached.isEmpty {
            allTracksInView = cached.map(decoratedLikeFlag)
            isTrackListLoading = false
        } else {
            allTracksInView = []
            isTrackListLoading = true
        }

        Task {
            let fetched: [TrackItem]
            if playlist.source == .qq {
                fetched = (try? await qq.getPlaylistSongs(externalId: playlist.externalId, dirId: playlist.externalKind)) ?? []
            } else {
                fetched = (try? await netease.getPlaylistTracks(playlistId: playlist.id)) ?? []
            }
            if !fetched.isEmpty {
                let numbered = fetched.enumerated().map { idx, t -> TrackItem in
                    var item = decoratedLikeFlag(t)
                    item.index = idx + 1
                    return item
                }
                allTracksInView = numbered
                if viewCoverUrl.isEmpty, let c = numbered.first?.coverUrl { viewCoverUrl = c }
                try? cacheService.savePlaylistTracks(cacheKey: cacheKey, tracks: numbered)
            }
            isTrackListLoading = false
        }
    }

    public func openAlbum(_ album: AlbumItem) {
        pushHistory()
        activeRoute = .album(album)
        isSearchView = false
        playlistFilterKeyword = ""
        viewTitle = album.name
        viewSubtitle = [album.artistName, album.yearText].filter { !$0.isEmpty }.joined(separator: " · ")
        viewCoverUrl = album.coverUrl
        allTracksInView = []
        isTrackListLoading = true

        Task {
            if album.source == .qq {
                let list = (try? await qq.getAlbumSongs(albumMid: album.externalId)) ?? []
                allTracksInView = list.enumerated().map { i, t in var x = decoratedLikeFlag(t); x.index = i + 1; return x }
            } else {
                if let res = try? await netease.getAlbumTracks(albumId: album.id) {
                    if !res.albumName.isEmpty { viewTitle = res.albumName }
                    if !res.coverUrl.isEmpty { viewCoverUrl = res.coverUrl }
                    if !res.artistName.isEmpty && viewSubtitle.isEmpty { viewSubtitle = res.artistName }
                    allTracksInView = res.tracks.enumerated().map { i, t in var x = decoratedLikeFlag(t); x.index = i + 1; return x }
                }
            }
            isTrackListLoading = false
        }
    }

    public func openAlbumForTrack(_ track: TrackItem) {
        if track.source == .qq && !track.externalAlbumId.isEmpty {
            var al = AlbumItem()
            al.source = .qq
            al.externalId = track.externalAlbumId
            al.name = track.album
            al.artistName = track.primaryArtistName
            al.coverUrl = track.coverUrl
            openAlbum(al)
        } else if track.source == .netease {
            Task {
                var targetId = track.albumId
                if targetId <= 0 && !track.album.isEmpty {
                    targetId = (try? await netease.searchAlbumIdByName(track.album, artistHint: track.primaryArtistName)) ?? 0
                }
                guard targetId > 0 else { return }
                var al = AlbumItem()
                al.id = targetId
                al.source = .netease
                al.name = track.album
                al.artistName = track.primaryArtistName
                al.coverUrl = track.coverUrl
                openAlbum(al)
            }
        }
    }

    public func openArtist(id: Int64 = 0, externalId: String = "", name: String, source: MusicSource? = nil) {
        let src = source ?? activeSource
        pushHistory()
        activeRoute = .artist
        currentArtistId = id
        currentArtistExternalId = externalId
        artistName = name
        artistAvatarUrl = ""
        artistBrief = ""
        artistFullBio = ""
        artistHotSongs = []
        artistAlbums = []

        Task {
            if src == .qq {
                var mid = externalId
                if mid.isEmpty, let found = try? await qq.searchArtists(keyword: name, limit: 1).first {
                    mid = found.externalId
                }
                guard !mid.isEmpty, let info = try? await qq.getArtistInfo(singerMid: mid, hotSongCount: 50) else { return }
                currentArtistExternalId = info.mid
                artistName = info.name
                artistAvatarUrl = info.avatarUrl
                artistBrief = info.brief
                artistFullBio = info.brief
                artistIsFollowed = info.isFollowed
                artistHotSongs = info.hotSongs.enumerated().map { i, t in var x = decoratedLikeFlag(t); x.index = i + 1; return x }
                artistAlbums = (try? await qq.getArtistAlbums(singerMid: info.mid, count: 24)) ?? []
            } else {
                guard let det = try? await netease.getArtistDetail(artistId: id, fallbackName: name) else { return }
                currentArtistId = det.artistId
                artistName = det.name
                artistAvatarUrl = det.avatarUrl
                artistBrief = det.briefDesc
                artistIsFollowed = det.isFollowed
                artistHotSongs = det.hotSongs.enumerated().map { i, t in var x = decoratedLikeFlag(t); x.index = i + 1; return x }
                artistAlbums = (try? await netease.getArtistAlbums(artistId: det.artistId, limit: 24)) ?? []
                artistFullBio = (try? await netease.getArtistFullDesc(artistId: det.artistId, fallbackBrief: det.briefDesc)) ?? det.briefDesc
            }
        }
    }

    public func toggleFollowCurrentArtist() {
        let next = !artistIsFollowed
        Task {
            let ok: Bool
            if activeSource == .qq && !currentArtistExternalId.isEmpty {
                ok = (try? await qq.setArtistFollowed(singerMid: currentArtistExternalId, follow: next)) ?? false
            } else if currentArtistId > 0 {
                ok = (try? await netease.toggleFollowArtist(artistId: currentArtistId, follow: next)) ?? false
            } else {
                ok = false
            }
            if ok {
                artistIsFollowed = next
                showToast(next ? "已关注 \(artistName)" : "已取消关注")
            } else {
                showToast("需要先登录对应平台账号")
            }
        }
    }

    public func updateSearchSuggestions() {
        suggestTask?.cancel()
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard activeSource == .netease, !kw.isEmpty else {
            isSearchSuggestVisible = false
            return
        }
        suggestTask = Task {
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            if let res = try? await netease.getSearchSuggest(keyword: kw),
               (!res.keywords.isEmpty || !res.artists.isEmpty || !res.songs.isEmpty) {
                searchSuggestions = res
                isSearchSuggestVisible = true
            } else {
                isSearchSuggestVisible = false
            }
        }
    }

    public func performSearch(_ explicitKeyword: String? = nil) {
        let kw = (explicitKeyword ?? searchText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        searchText = kw
        isSearchSuggestVisible = false
        pushHistory()
        activeRoute = .search(kw)
        isSearchView = true
        playlistFilterKeyword = ""
        viewTitle = "“\(kw)” 的搜索结果"
        viewSubtitle = activeSource == .netease ? "网易云音乐音源" : "QQ 音乐音源"
        viewCoverUrl = ""
        searchArtists = []
        allTracksInView = []
        isTrackListLoading = true

        Task {
            if activeSource == .netease {
                async let pSongs = (try? await netease.searchSongs(keyword: kw, limit: 40)) ?? []
                async let pSug = try? await netease.getSearchSuggest(keyword: kw)
                let (songs, sug) = await (pSongs, pSug)
                allTracksInView = songs.enumerated().map { i, t in var x = decoratedLikeFlag(t); x.index = i + 1; return x }
                searchArtists = sug?.artists ?? []
            } else {
                let songs = (try? await qq.searchSongs(keyword: kw, limit: 40)) ?? []
                allTracksInView = songs.enumerated().map { i, t in var x = decoratedLikeFlag(t); x.index = i + 1; return x }
                searchArtists = (try? await qq.searchArtists(keyword: kw, fallbackTracks: songs, limit: 6)) ?? []
            }
            isTrackListLoading = false
        }
    }

    // MARK: - 音频播放、音质就地切换与红心
    public func playAllInCurrentView(shuffle: Bool = false) {
        guard !allTracksInView.isEmpty else { return }
        if shuffle {
            playMode = .shuffle
            audioEngine.mode = .shuffle
        }
        let target = shuffle ? (allTracksInView.randomElement() ?? allTracksInView[0]) : allTracksInView[0]
        Task { await playTrack(target, inQueue: allTracksInView, sourceName: viewTitle.isEmpty ? "当前列表" : viewTitle) }
    }

    public func playTrack(_ track: TrackItem, inQueue tracks: [TrackItem]?, sourceName: String?) async {
        playbackRequestGeneration += 1
        let request = playbackRequestGeneration
        if let sourceName, !sourceName.isEmpty {
            queueSourceName = sourceName
            if sourceName != "歌曲漫游" { isRoamingMode = false }
        }
        let decoratedTrack = decoratedLikeFlag(track)
        if let tracks, !tracks.isEmpty {
            let decoratedList = tracks.map(decoratedLikeFlag)
            audioEngine.setQueueAndSelect(decoratedList, selected: decoratedTrack)
            queue = audioEngine.queue
        } else if queue.isEmpty {
            audioEngine.setQueueAndSelect([decoratedTrack], selected: decoratedTrack)
            queue = audioEngine.queue
        }

        currentTrack = decoratedTrack
        syncQueuePlayingFlags()
        Task { await refreshArtworkAndLyrics(for: decoratedTrack) }

        let targetQuality = decoratedTrack.source == .qq ? settings.qqQuality : settings.quality
        guard let resolved = await resolvePlayableURL(for: decoratedTrack, quality: targetQuality) else { return }
        guard request == playbackRequestGeneration, !Task.isCancelled else { return }
        actualQuality = resolved.quality

        do {
            try await audioEngine.play(track: decoratedTrack, url: resolved.url, startPosition: 0, startPlaying: true)
            guard request == playbackRequestGeneration, !Task.isCancelled else { return }
            nowPlaying.update(track: decoratedTrack, position: 0, isPlaying: true, artwork: currentCoverImage)
        } catch {
            if !(error is CancellationError) {
                showToast("无法播放《\(decoratedTrack.name)》：\(error.localizedDescription)")
            }
        }
    }

    private func prefetchNextTrack(_ next: TrackItem) async {
        guard !audioEngine.hasPreloaded(track: next) else { return }
        let request = playbackRequestGeneration
        let current = audioEngine.currentTrack?.identity
        let q = next.source == .qq ? settings.qqQuality : settings.quality
        guard let resolved = await resolvePlayableURL(for: next, quality: q, silent: true) else { return }
        guard request == playbackRequestGeneration, current == audioEngine.currentTrack?.identity,
              audioEngine.peekNextTrack()?.identity == next.identity, !Task.isCancelled else { return }
        try? await audioEngine.prepareNext(track: next, url: resolved.url)
    }

    private func resolvePlayableURL(for track: TrackItem, quality: AudioQuality, silent: Bool = false) async -> (url: URL, quality: AudioQuality)? {
        if track.source == .qq {
            let res = try? await qq.getSongUrl(songMid: track.externalId, quality: quality, mediaMidHint: track.mediaMid)
            if let uStr = res?.url, let url = URL(string: uStr) {
                return (url, res?.actualQuality ?? quality)
            }
            if !silent { showToast(res?.error ?? "该 QQ 音乐曲目需登录会员账号播放") }
            return nil
        } else {
            let res = try? await netease.getSongUrl(songId: track.id, quality: quality)
            if let uStr = res?.url, let url = URL(string: uStr) {
                let actual = AudioQuality.fromApiLevel(res?.level) ?? quality
                return (url, actual)
            }
            if !silent { showToast("《\(track.name)》暂无播放权限（可能需网易云黑胶 VIP）") }
            return nil
        }
    }

    public func togglePlayPause() {
        if currentTrack != nil && audioEngine.currentURL == nil, let cur = currentTrack {
            Task { await playTrack(cur, inQueue: queue, sourceName: queueSourceName) }
            return
        }
        audioEngine.togglePlayPause()
    }

    public func playNext() {
        guard let next = audioEngine.getNextTrack(manual: true) else { return }
        Task { await playTrack(next, inQueue: nil, sourceName: nil) }
    }

    public func playPrevious() {
        if position > 3.5 {
            seek(to: 0)
            return
        }
        guard let prev = audioEngine.getPreviousTrack() else { return }
        Task { await playTrack(prev, inQueue: nil, sourceName: nil) }
    }

    public func cyclePlayMode() {
        playMode = audioEngine.cyclePlayMode()
        let label = playMode == .sequential ? "列表循环" : playMode == .singleLoop ? "单曲循环" : "随机播放"
        showToast("已切换为：\(label)")
    }

    public func seek(to seconds: TimeInterval) {
        position = max(0, seconds)
        updateActiveLyric(at: position)
        Task { await audioEngine.seek(to: seconds) }
    }

    public func switchAudioQuality(_ newQuality: AudioQuality) {
        let src = currentTrack?.source ?? activeSource
        if src == .qq {
            settings.qqQuality = newQuality
        } else {
            settings.quality = newQuality
        }
        persistSettings()

        guard let cur = currentTrack else {
            actualQuality = newQuality
            return
        }
        let savedPos = position
        let wasPlaying = isPlaying
        playbackRequestGeneration += 1
        let request = playbackRequestGeneration
        Task {
            guard let resolved = await resolvePlayableURL(for: cur, quality: newQuality) else { return }
            guard request == playbackRequestGeneration, !Task.isCancelled else { return }
            actualQuality = resolved.quality
            do {
                try await audioEngine.play(track: cur, url: resolved.url, startPosition: savedPos, startPlaying: wasPlaying, fadeInMs: 180)
                guard request == playbackRequestGeneration, !Task.isCancelled else { return }
                showToast("音质已切换至：\(resolved.quality.badgeText(for: cur.source))")
            } catch {
                if request == playbackRequestGeneration && !(error is CancellationError) {
                    showToast("音质切换失败：\(error.localizedDescription)")
                }
            }
        }
    }

    public func toggleLike(_ target: TrackItem? = nil) {
        guard let track = target ?? currentTrack else { return }
        let nextLiked = !isTrackLiked(track)
        Task {
            let ok: Bool
            if track.source == .qq {
                ok = (try? await qq.setSongLiked(songId: abs(track.id), liked: nextLiked)) ?? false
                if ok {
                    if nextLiked { likedQQMids.insert(track.externalId) } else { likedQQMids.remove(track.externalId) }
                }
            } else {
                ok = (try? await netease.toggleLikeSong(songId: track.id, like: nextLiked)) ?? false
                if ok {
                    if nextLiked { likedNeteaseIds.insert(track.id) } else { likedNeteaseIds.remove(track.id) }
                }
            }
            if ok {
                applyLikeMutation(for: track, liked: nextLiked)
                showToast(nextLiked ? "已添加到我喜欢的音乐" : "已取消喜欢")
            } else {
                showToast("请先登录账号后再收藏歌曲")
            }
        }
    }

    private func isTrackLiked(_ track: TrackItem) -> Bool {
        if track.source == .qq { return likedQQMids.contains(track.externalId) }
        return likedNeteaseIds.contains(track.id)
    }

    private func decoratedLikeFlag(_ track: TrackItem) -> TrackItem {
        var t = track
        t.isLiked = isTrackLiked(track)
        t.isPlaying = isPlaying && currentTrack?.identity == track.identity
        return t
    }

    private func applyLikeMutation(for track: TrackItem, liked: Bool) {
        if currentTrack?.identity == track.identity { currentTrack?.isLiked = liked }
        for i in allTracksInView.indices where allTracksInView[i].identity == track.identity {
            allTracksInView[i].isLiked = liked
        }
        for i in queue.indices where queue[i].identity == track.identity {
            queue[i].isLiked = liked
        }
        for i in newSongs.indices where newSongs[i].identity == track.identity {
            newSongs[i].isLiked = liked
        }
        onMenuBarStateChanged?()
    }

    private func syncQueuePlayingFlags() {
        let curId = currentTrack?.identity
        for i in allTracksInView.indices {
            allTracksInView[i].isPlaying = isPlaying && allTracksInView[i].identity == curId
        }
        for i in queue.indices {
            queue[i].isPlaying = isPlaying && queue[i].identity == curId
        }
    }

    // MARK: - 封面动态取色与双语歌词同步
    private func refreshArtworkAndLyrics(for track: TrackItem) async {
        async let fetchedLyrics: [LyricLine] = {
            if track.source == .qq {
                return (try? await qq.getLyrics(songMid: track.externalId, songId: abs(track.id))) ?? []
            } else {
                return (try? await netease.getLyrics(songId: track.id)) ?? []
            }
        }()

        async let fetchedImage: NSImage? = imageCache.getImage(track.coverUrl, decodeSize: 380)

        let (lrc, img) = await (fetchedLyrics, fetchedImage)
        guard currentTrack?.identity == track.identity else { return }

        currentCoverImage = img
        if let img {
            coverPalette = ColorExtractor.extract(img)
        } else {
            coverPalette = AmbientPalette()
        }

        lyrics = lrc.map { line in
            var copy = line
            copy.showTranslation = settings.showLyricsTranslation
            return copy
        }
        lyricsOffsetSeconds = perTrackLyricsOffsets[track.identity] ?? 0.0
        activeLyricIndex = -1
        updateActiveLyric(at: position)
        nowPlaying.update(track: track, position: position, duration: duration, isPlaying: isPlaying, artwork: img)
        onDesktopLyricsStateChanged?()
    }

    private func updateActiveLyric(at pos: TimeInterval) {
        guard !lyrics.isEmpty else {
            if activeLyricIndex != -1 { activeLyricIndex = -1 }
            return
        }
        let targetTime = pos + 0.12 + lyricsOffsetSeconds
        var idx = -1
        for i in lyrics.indices {
            if lyrics[i].time <= targetTime { idx = i } else { break }
        }
        if idx != activeLyricIndex {
            activeLyricIndex = idx
            onDesktopLyricsStateChanged?()
        }
    }

    public func seekToLyricLine(_ line: LyricLine) {
        seek(to: max(0, line.time - lyricsOffsetSeconds))
    }

    public func adjustImmersiveFontSize(by delta: Double) {
        let cur = settings.immersiveLyricsFontSize.isFinite ? settings.immersiveLyricsFontSize : 29.0
        settings.immersiveLyricsFontSize = min(42.0, max(18.0, cur + delta))
        persistSettings()
    }

    public func adjustLyricsOffset(by delta: Double) {
        let next = ((lyricsOffsetSeconds + delta) * 10).rounded() / 10
        lyricsOffsetSeconds = min(15.0, max(-15.0, next))
        if let id = currentTrack?.identity {
            perTrackLyricsOffsets[id] = lyricsOffsetSeconds
        }
        updateActiveLyric(at: position)
    }

    public func resetLyricsOffset() {
        lyricsOffsetSeconds = 0.0
        if let id = currentTrack?.identity {
            perTrackLyricsOffsets.removeValue(forKey: id)
        }
        updateActiveLyric(at: position)
    }

    public func toggleTranslation() {
        settings.showLyricsTranslation.toggle()
        for i in lyrics.indices {
            lyrics[i].showTranslation = settings.showLyricsTranslation
        }
        persistSettings()
        onDesktopLyricsStateChanged?()
    }

    // MARK: - 桌面悬浮歌词、鼠标穿透与菜单栏联动
    public func toggleDesktopLyrics() {
        isDesktopLyricsOpen.toggle()
        audioEngine.setBackgroundMode(isLowPowerMode, keepLyricTicks: isDesktopLyricsOpen)
        onDesktopLyricsStateChanged?()
        onMenuBarStateChanged?()
    }

    public func toggleDesktopLyricsClickThrough() {
        settings.desktopLyricsClickThrough.toggle()
        persistSettings()
        onDesktopLyricsStateChanged?()
        onMenuBarStateChanged?()
        showToast(settings.desktopLyricsClickThrough ? "桌面歌词已开启鼠标穿透（可在顶栏菜单或歌词页解除）" : "已解除桌面歌词鼠标穿透")
    }

    // MARK: - 应用内三通道扫码登录与手动粘贴 Cookie
    public func openLoginModal(for source: MusicSource) {
        isSettingsOpen = false
        loginTargetSource = source
        isLoginModalOpen = true
        refreshLoginQrCode()
    }

    public func closeLoginModal() {
        qrPollingTask?.cancel()
        qrPollingTask = nil
        isLoginModalOpen = false
    }

    public func switchQQLoginChannel(_ channel: QQLoginChannel) {
        guard qqLoginChannel != channel else { return }
        qqLoginChannel = channel
        refreshLoginQrCode()
    }

    public func refreshLoginQrCode() {
        qrPollingTask?.cancel()
        qrCodeImage = nil
        isQrExpired = false
        qrStatusText = "正在获取登录二维码..."

        qrPollingTask = Task {
            if loginTargetSource == .netease {
                let result = try? await netease.createQrKey()
                guard !Task.isCancelled else { return }
                guard let key = result, !key.isEmpty else {
                    qrStatusText = "二维码获取失败，请点击重试"
                    isQrExpired = true
                    return
                }
                qrCodeImage = QrCodeGenerator.generate(url: NeteaseApiClient.qrLoginUrl(key), size: 420)
                qrStatusText = "请使用网易云音乐 App 扫码登录"

                while !Task.isCancelled && isLoginModalOpen {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, let status = try? await netease.checkQrStatus(key) else { continue }
                    guard !Task.isCancelled else { return }
                    switch status.code {
                    case 800:
                        qrStatusText = "二维码已过期，请点击刷新"
                        isQrExpired = true
                        return
                    case 801:
                        qrStatusText = "等待手机扫码..."
                    case 802:
                        qrStatusText = "已扫码，请在手机上确认登录"
                    case 803:
                        qrStatusText = "登录成功！"
                        // 成功后继续同步账号，不取消正在执行此分支的任务。
                        qrPollingTask = nil
                        closeLoginModal()
                        await syncAccountProfiles()
                        if activeSource == .netease { await loadAllForActiveSource() }
                        showToast("欢迎回来，\(neteaseUser.nickname)")
                        return
                    default:
                        break
                    }
                }
            } else {
                if qqLoginChannel == .qq {
                    let result = try? await qq.createLoginQr()
                    guard !Task.isCancelled else { return }
                    guard let pngData = result, let img = NSImage(data: pngData) else {
                        qrStatusText = "QQ 二维码获取失败，请点击刷新或改用粘贴 Cookie"
                        isQrExpired = true
                        return
                    }
                    qrCodeImage = img
                    qrStatusText = "请使用手机 QQ 扫码登录"
                    while !Task.isCancelled && isLoginModalOpen && qqLoginChannel == .qq {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled, let st = try? await qq.pollQrLogin() else { continue }
                        guard !Task.isCancelled else { return }
                        qrStatusText = st.message
                        if st.status == .expired || st.status == .failed {
                            isQrExpired = true
                            return
                        } else if st.status == .success {
                            await finalizeQQLoginSuccess()
                            return
                        }
                    }
                } else {
                    let result = try? await qq.createWeChatLoginQr()
                    guard !Task.isCancelled else { return }
                    guard let pngData = result, let img = NSImage(data: pngData) else {
                        qrStatusText = "微信二维码获取失败，请点击刷新"
                        isQrExpired = true
                        return
                    }
                    qrCodeImage = img
                    qrStatusText = "请使用手机微信扫码登录 QQ 音乐"
                    while !Task.isCancelled && isLoginModalOpen && qqLoginChannel == .wechat {
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, let st = try? await qq.pollWeChatQrLogin() else { continue }
                        guard !Task.isCancelled else { return }
                        qrStatusText = st.message
                        if st.status == .expired || st.status == .failed {
                            isQrExpired = true
                            return
                        } else if st.status == .success {
                            await finalizeQQLoginSuccess()
                            return
                        }
                    }
                }
            }
        }
    }

    private func finalizeQQLoginSuccess() async {
        qrPollingTask = nil
        closeLoginModal()
        await syncAccountProfiles()
        activeSource = .qq
        await loadAllForActiveSource()
        showToast("QQ 音乐登录成功：\(qqNickname.isEmpty ? "已同步账号" : qqNickname)")
    }

    public func saveManualQQCookie(_ rawCookie: String) {
        Task {
            let ok = (try? await qq.saveCookieString(rawCookie)) ?? false
            if ok {
                await syncAccountProfiles()
                if activeSource == .qq { await loadAllForActiveSource() }
                showToast("QQ 音乐 Cookie 保存成功")
            } else {
                showToast("Cookie 无效：请确保包含 qqmusic_key 或 qm_keyst")
            }
        }
    }

    public func logoutSource(_ source: MusicSource) {
        Task {
            if source == .netease {
                try? await netease.logout()
                neteaseUser = UserProfile()
                likedNeteaseIds.removeAll()
                showToast("已退出网易云音乐账号")
            } else {
                try? await qq.clearCookie()
                qqLoggedIn = false
                qqNickname = ""
                qqAvatarUrl = ""
                qqIsVip = false
                qqVipLabel = ""
                likedQQMids.removeAll()
                showToast("已退出 QQ 音乐账号")
            }
            if activeSource == source {
                await loadAllForActiveSource()
            }
        }
    }

    // MARK: - 设置项更新与系统资源维护
    public func applyThemePreset(_ preset: ThemePresetKey) {
        settings.themePreset = preset.rawValue
        persistSettings()
    }

    public func setPauseFadeMs(_ ms: Int) {
        settings.pauseFadeMs = ms
        audioEngine.pauseFadeMs = ms
        persistSettings()
    }

    public func setTargetFps(_ fps: Int) {
        settings.targetFps = fps
        persistSettings()
    }

    public func persistSettings() {
        try? settingsService.save(settings)
        onMenuBarStateChanged?()
        onDesktopLyricsStateChanged?()
    }

    public func refreshDiagnostics() {
        processMemoryMB = Self.queryResidentMemoryMB()
        Task {
            let stats = await imageCache.getDiskCacheStats()
            let mb = Double(stats.totalBytes) / (1024.0 * 1024.0)
            diskCacheSummary = String(format: "封面磁盘缓存：%.1f MB（%d 张）", mb, stats.fileCount)
        }
    }

    public func trimMemoryNow() {
        imageCache.trimMemory()
        URLCache.shared.removeAllCachedResponses()
        refreshDiagnostics()
        showToast("已释放大图内存缓存池")
    }

    public func clearCoverDiskCacheNow() {
        Task {
            let removed = await imageCache.clearDiskCache()
            refreshDiagnostics()
            showToast(removed > 0 ? "已清理 \(removed) 张封面缓存" : "封面缓存已清空")
        }
    }

    public func openAppDataInFinder() {
        let dir = paths.settings.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    public func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            toastMessage = text
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }

    private static func queryResidentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 24.0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }
}
