import Foundation

public enum AudioQuality: String, Codable, CaseIterable, Sendable {
    case standard, higher, exHigh, lossless, hiRes, spatial, master
    public var apiLevel: String {
        switch self {
        case .exHigh: return "exhigh"
        case .hiRes: return "hires"
        case .spatial: return "jyeffect"
        case .master: return "jymaster"
        default: return rawValue
        }
    }
    public static func fromApiLevel(_ level: String?) -> AudioQuality? {
        switch level?.lowercased() {
        case "jymaster": return .master
        case "jyeffect", "sky", "dolby": return .spatial
        default: return allCases.first { $0.apiLevel == level?.lowercased() }
        }
    }
    public func displayName(for source: MusicSource = .netease) -> String {
        if source == .qq {
            switch self {
            case .master: return "臻品母带 2.0"
            case .spatial: return "臻品全景声"
            case .hiRes: return "Hi-Res 品质"
            case .lossless: return "SQ 无损"
            case .exHigh, .higher: return "HQ 高品质"
            case .standard: return "标准品质"
            }
        }
        switch self {
        case .master: return "超清母带"
        case .spatial: return "高清臻音"
        case .hiRes: return "Hi-Res"
        case .lossless: return "无损"
        case .exHigh: return "极高"
        case .higher: return "较高"
        case .standard: return "标准"
        }
    }
    public func badgeText(for source: MusicSource = .netease) -> String {
        let name = displayName(for: source)
        return source == .netease && [.standard, .higher, .exHigh, .lossless].contains(self) ? name + "音质" : name
    }
}

public enum MusicSource: String, Codable, CaseIterable, Sendable { case netease, qq }
public enum PlayMode: String, Codable, CaseIterable, Sendable { case sequential, singleLoop, shuffle }

public struct ArtistRef: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64
    public var name: String
    public var externalId: String
    public var hasTrailingSeparator: Bool
    public init(id: Int64 = 0, name: String = "", externalId: String = "", hasTrailingSeparator: Bool = false) {
        self.id = id; self.name = name; self.externalId = externalId; self.hasTrailingSeparator = hasTrailingSeparator
    }
}

public struct StatsRankRow: Codable, Identifiable, Hashable, Sendable {
    public var rank = ""
    public var name = ""
    public var artists = ""
    public var countText = ""
    public var coverUrl = ""
    public var track: TrackItem?
    public var id: String { rank }
    public init() {}
}

public struct StatsFriendRow: Codable, Identifiable, Hashable, Sendable {
    public var rank = ""
    public var nickname = ""
    public var durationText = ""
    public var id: String { rank }
    public init() {}
}

public struct TrackItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64 = 0
    public var source: MusicSource = .netease
    public var externalId = ""
    public var mediaMid = ""
    public var name = ""
    public var artists = ""
    public var primaryArtistId: Int64 = 0
    public var primaryArtistName = ""
    public var externalArtistId = ""
    public var externalAlbumId = ""
    private var storedArtistList: [ArtistRef] = []
    public var artistList: [ArtistRef] {
        get {
            if !storedArtistList.isEmpty { return storedArtistList }
            let names = artists.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return names.enumerated().map { ArtistRef(id: $0.offset == 0 ? primaryArtistId : 0, name: $0.element,
                externalId: $0.offset == 0 ? externalArtistId : "", hasTrailingSeparator: $0.offset < names.count - 1) }
        }
        set { storedArtistList = newValue }
    }
    public var albumId: Int64 = 0
    public var album = ""
    public var coverUrl = ""
    public var durationMs: Int64 = 0
    public var fee = 0
    public var index = 0
    public var isPlaying = false
    public var isLiked = false
    /// 跨音源队列应使用此标识，避免两平台数字编号碰撞。
    public var identity: String { "\(source.rawValue):\(externalId.isEmpty ? String(id) : externalId)" }
    public var thumbCoverUrl: String { thumbnailURL(coverUrl, source: source) }
    public var durationText: String {
        let seconds = max(0, durationMs) / 1000
        return seconds >= 3600 ? String(format: "%lld:%02lld:%02lld", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02lld:%02lld", seconds / 60, seconds % 60)
    }
    public var vipBadge: String { fee == 1 ? "VIP" : "" }
    public init(id: Int64 = 0, source: MusicSource = .netease, externalId: String = "", name: String = "",
                artists: String = "", album: String = "", coverUrl: String = "", durationMs: Int64 = 0, fee: Int = 0) {
        self.id = id; self.source = source; self.externalId = externalId; self.name = name
        self.artists = artists; self.album = album; self.coverUrl = coverUrl; self.durationMs = durationMs; self.fee = fee
    }
    private enum CodingKeys: String, CodingKey {
        case id, source, externalId, mediaMid, name, artists, primaryArtistId, primaryArtistName, externalArtistId, externalAlbumId
        case storedArtistList = "artistList"
        case albumId, album, coverUrl, durationMs, fee, index, isPlaying, isLiked
    }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        source = try c.decodeIfPresent(MusicSource.self, forKey: .source) ?? .netease
        externalId = try c.decodeIfPresent(String.self, forKey: .externalId) ?? ""
        mediaMid = try c.decodeIfPresent(String.self, forKey: .mediaMid) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        artists = try c.decodeIfPresent(String.self, forKey: .artists) ?? ""
        primaryArtistId = try c.decodeIfPresent(Int64.self, forKey: .primaryArtistId) ?? 0
        primaryArtistName = try c.decodeIfPresent(String.self, forKey: .primaryArtistName) ?? ""
        externalArtistId = try c.decodeIfPresent(String.self, forKey: .externalArtistId) ?? ""
        externalAlbumId = try c.decodeIfPresent(String.self, forKey: .externalAlbumId) ?? ""
        storedArtistList = try c.decodeIfPresent([ArtistRef].self, forKey: .storedArtistList) ?? []
        albumId = try c.decodeIfPresent(Int64.self, forKey: .albumId) ?? 0
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        coverUrl = try c.decodeIfPresent(String.self, forKey: .coverUrl) ?? ""
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        fee = try c.decodeIfPresent(Int.self, forKey: .fee) ?? 0
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        isLiked = try c.decodeIfPresent(Bool.self, forKey: .isLiked) ?? false
    }
}

public struct PlaylistItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64 = 0
    public var name = ""
    public var source: MusicSource = .netease
    public var externalId = ""
    public var externalKind = 0
    public var coverUrl = ""
    public var trackCount = 0
    public var playCount: Int64 = 0
    public var updateFrequency = ""
    public var creatorName = ""
    public var description = ""
    public var isMine = false
    public var thumbCoverUrl: String { thumbnailURL(coverUrl, source: source) }
    public var playCountText: String {
        if playCount >= 100_000_000 {
            let s = String(format: "%.1f", Double(playCount) / 100_000_000)
            return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "亿"
        }
        if playCount >= 10_000 { return "\(playCount / 10_000)万" }
        return playCount > 0 ? String(playCount) : ""
    }
    public init(id: Int64 = 0, name: String = "", source: MusicSource = .netease, coverUrl: String = "", playCount: Int64 = 0) {
        self.id = id; self.name = name; self.source = source; self.coverUrl = coverUrl; self.playCount = playCount
    }
}

private func thumbnailURL(_ url: String, source: MusicSource) -> String {
    guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
    if source == .qq { return url.replacingOccurrences(of: "R300x300", with: "R150x150", options: .caseInsensitive) }
    return url.lowercased().contains("param=") ? url : url + (url.contains("?") ? "&" : "?") + "param=80y80"
}

public struct UserProfile: Codable, Identifiable, Hashable, Sendable {
    public var userId: Int64
    public var nickname: String
    public var avatarUrl: String
    public var vipType: Int
    public var id: Int64 { userId }
    public var isLoggedIn: Bool { userId > 0 }
    public init(userId: Int64 = 0, nickname: String = "", avatarUrl: String = "", vipType: Int = 0) {
        self.userId = userId; self.nickname = nickname; self.avatarUrl = avatarUrl; self.vipType = vipType
    }
}

public struct LyricLine: Codable, Identifiable, Hashable, Sendable {
    /// 时间单位为秒，解析时先计算整数毫秒，避免小数位换算偏差。
    public var time: TimeInterval
    public var text: String
    public var translation: String
    public var showTranslation = true
    public var isActive = false
    public var isPast = false
    public var blurRadius = 0.0
    public var lineOpacity = 0.45
    public var id: String { "\(time):\(text)" }
    public var hasTranslation: Bool { !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var displayTranslation: Bool { showTranslation && hasTranslation }
    public init(time: TimeInterval = 0, text: String = "", translation: String = "") {
        self.time = time; self.text = text; self.translation = translation
    }
}

public struct AlbumItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64 = 0
    public var source: MusicSource = .netease
    public var externalId = ""
    public var name = ""
    public var artistName = ""
    public var coverUrl = ""
    public var size = 0
    public var publishTimeMs: Int64 = 0
    public var yearText: String { formattedDate("yyyy年") }
    public var dateText: String { formattedDate("yyyy年M月d日") }
    public init() {}
    private func formattedDate(_ format: String) -> String {
        guard publishTimeMs > 0 else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = format
        return f.string(from: Date(timeIntervalSince1970: Double(publishTimeMs) / 1000))
    }
}

public struct ArtistSuggestion: Codable, Identifiable, Hashable, Sendable {
    public var id: Int64
    public var source: MusicSource
    public var externalId: String
    public var name: String
    public var avatarUrl: String
    public init(id: Int64 = 0, source: MusicSource = .netease, externalId: String = "", name: String = "", avatarUrl: String = "") {
        self.id = id; self.source = source; self.externalId = externalId; self.name = name; self.avatarUrl = avatarUrl
    }
}

public struct SearchSuggestResult: Codable, Identifiable, Hashable, Sendable {
    public var keywords: [String] = []
    public var artists: [ArtistSuggestion] = []
    public var songs: [TrackItem] = []
    public var id: String { keywords.joined(separator: "\u{1f}") }
    public init() {}
}

public struct RGBAColor: Codable, Identifiable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double
    public var id: String { "\(red),\(green),\(blue),\(alpha)" }
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }
    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.init(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, alpha: Double(a) / 255)
    }
}

public struct AmbientPalette: Codable, Identifiable, Hashable, Sendable {
    public var primary: RGBAColor
    public var secondary: RGBAColor
    public var accent: RGBAColor
    public var deepBase: RGBAColor
    public var id: String { [primary.id, secondary.id, accent.id, deepBase.id].joined(separator: ";") }
    public init(primary: RGBAColor = .init(r: 48, g: 36, b: 78), secondary: RGBAColor = .init(r: 28, g: 52, b: 88),
                accent: RGBAColor = .init(r: 96, g: 42, b: 74), deepBase: RGBAColor = .init(r: 14, g: 14, b: 20)) {
        self.primary = primary; self.secondary = secondary; self.accent = accent; self.deepBase = deepBase
    }
}

public enum QqQrStatus: String, Codable, Sendable { case waiting, scanned, success, expired, failed }
public struct QqQrState: Codable, Hashable, Sendable {
    public var status: QqQrStatus
    public var message: String
    public init(status: QqQrStatus, message: String) { self.status = status; self.message = message }
}
public struct QqArtistInfo: Codable, Identifiable, Hashable, Sendable {
    public var mid = ""
    public var id: Int64 = 0
    public var name = ""
    public var avatarUrl = ""
    public var brief = ""
    public var fans: Int64 = 0
    public var songCount = 0
    public var albumCount = 0
    public var isFollowed = false
    public var hotSongs: [TrackItem] = []
    public init() {}
}
public struct QqListenStat: Codable, Hashable, Sendable {
    public var todaySeconds: Int
    public var level: Int
    public var levelName: String
    public var value: Int64
    public var nextValue: Int64
    public init(todaySeconds: Int, level: Int, levelName: String, value: Int64, nextValue: Int64) {
        self.todaySeconds = todaySeconds; self.level = level; self.levelName = levelName; self.value = value; self.nextValue = nextValue
    }
}
public struct QqFriendRank: Codable, Identifiable, Hashable, Sendable {
    public var rank: Int
    public var nickname: String
    public var avatarUrl: String
    public var seconds: Int
    public var id: Int { rank }
    public init(rank: Int, nickname: String, avatarUrl: String, seconds: Int) {
        self.rank = rank; self.nickname = nickname; self.avatarUrl = avatarUrl; self.seconds = seconds
    }
}
