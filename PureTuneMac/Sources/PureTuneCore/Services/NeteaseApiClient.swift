import Foundation

public actor NeteaseApiClient {
    public private(set) var currentUser = UserProfile()
    public let paths: AppPaths
    private let http: APIHTTPClient
    private var urlCache: [String: (value: SongURL, expires: Date)] = [:]
    private var sessionGeneration = 0
    public struct SongURL: Sendable, Equatable {
        public var url: String?
        public var level: String?
        public var size: Int64
        public init(url: String? = nil, level: String? = nil, size: Int64 = 0) { self.url = url; self.level = level; self.size = size }
    }
    public struct ArtistDetail: Sendable {
        public var artistId: Int64
        public var name: String
        public var avatarUrl: String
        public var briefDesc: String
        public var isFollowed: Bool
        public var hotSongs: [TrackItem]
        public init(artistId: Int64, name: String, avatarUrl: String, briefDesc: String, isFollowed: Bool, hotSongs: [TrackItem]) {
            self.artistId = artistId; self.name = name; self.avatarUrl = avatarUrl; self.briefDesc = briefDesc
            self.isFollowed = isFollowed; self.hotSongs = hotSongs
        }
    }
    public init(paths: AppPaths = AppPaths(), transport: any HTTPTransport = URLSessionTransport()) {
        self.paths = paths
        let saved = DiskStore.load([String: String].self, from: paths.neteaseSession) ?? [:]
        let cookies = ["os": "pc", "appver": "3.0.18.203152", "channel": "netease"].merging(saved) { _, new in new }
        http = APIHTTPClient(transport: transport, referer: "https://music.163.com/", cookies: cookies, domain: ".music.163.com")
    }
    public func saveSession() async throws { try DiskStore.save(await http.cookies(for: "https://music.163.com"), to: paths.neteaseSession, privateFile: true) }
    public func logout() async throws {
        sessionGeneration += 1; currentUser = UserProfile(); urlCache.removeAll()
        await http.clearCookies()
        for (name, value) in ["os": "pc", "appver": "3.0.18.203152", "channel": "netease"] {
            await http.setCookie(name, value: value, domain: ".music.163.com")
        }
        if FileManager.default.fileExists(atPath: paths.neteaseSession.path) { try FileManager.default.removeItem(at: paths.neteaseSession) }
    }
    public func sessionCookies() async -> [String: String] { await http.cookies(for: "https://music.163.com") }
    private func post(_ path: String, _ payload: JSONValue = [:], eapi: Bool = false) async throws -> JSONValue {
        let csrf = await http.cookies(for: "https://music.163.com")["__csrf"] ?? ""
        let json = try payload.jsonString()
        let encrypted = try eapi ? NeteaseCrypto.encryptEApi(apiPath: path, jsonPayload: json) : NeteaseCrypto.encryptWeApi(jsonPayload: json)
        let url = eapi ? "https://interface3.music.163.com" + path.replacingOccurrences(of: "/api/", with: "/eapi/")
            : "https://music.163.com" + path + (csrf.isEmpty ? "" : (path.contains("?") ? "&" : "?") + "csrf_token=" + queryEscape(csrf))
        let response = try await http.request(url, method: "POST", body: formData(encrypted), contentType: "application/x-www-form-urlencoded")
        return try JSONDecoder().decode(JSONValue.self, from: response.data)
    }
    private func optionalPost(_ path: String, _ payload: JSONValue = [:], eapi: Bool = false) async throws -> JSONValue {
        do { return try await post(path, payload, eapi: eapi) }
        catch { try checkCancellation(error); return .null }
    }
    public func createQrKey() async throws -> String? {
        let key = try await post("/weapi/login/qrcode/unikey", ["type": 1])["unikey"].stringValue
        return key.isEmpty ? nil : key
    }
    public nonisolated static func qrLoginUrl(_ unikey: String) -> String { "https://music.163.com/login?codekey=" + queryEscape(unikey) }
    public func checkQrStatus(_ unikey: String) async throws -> (code: Int, message: String) {
        let generation = sessionGeneration
        let response = try await post("/weapi/login/qrcode/client/login", ["key": .init(unikey), "type": 1])
        let code = response["code"].isNull ? -1 : response["code"].intValue
        if code == 803, generation == sessionGeneration { try await saveSession(); _ = try await refreshUserProfile() }
        return (code, response["message"].stringValue)
    }
    @discardableResult
    public func refreshUserProfile() async throws -> UserProfile {
        let generation = sessionGeneration
        let data = try await optionalPost("/weapi/nuser/account/get")["profile"]
        guard generation == sessionGeneration else { return currentUser }
        currentUser = UserProfile(userId: data["userId"].int64Value, nickname: data["nickname"].stringValue,
            avatarUrl: Self.ensureHttps(data["avatarUrl"].stringValue), vipType: data["vipType"].intValue)
        if !currentUser.isLoggedIn { try await ensureGuestCookie() }
        return currentUser
    }
    public func ensureGuestCookie() async throws {
        let cookies = await sessionCookies()
        guard cookies["MUSIC_A", default: ""].isEmpty, cookies["MUSIC_U", default: ""].isEmpty else { return }
        let device = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
        _ = try await optionalPost("/weapi/register/anonimous", ["username": .init(Data("\(device) 1".utf8).base64EncodedString())])
        try await saveSession()
    }
    public func getUserPlaylists(userId: Int64) async throws -> [PlaylistItem] {
        try await post("/weapi/user/playlist", ["uid": .init(userId), "limit": 100, "offset": 0, "includeVideo": true])["playlist"].arrayValue.map { Self.playlist($0, userId: userId) }
    }
    public func getPersonalizedPlaylists(limit: Int = 14) async throws -> [PlaylistItem] {
        try await post("/weapi/personalized/playlist", ["limit": .init(limit), "total": true, "n": 1000])["result"].arrayValue.map { Self.playlist($0) }
    }
    public func getTopPlaylists(limit: Int = 12, offset: Int = 0, cat: String = "全部") async throws -> [PlaylistItem] {
        try await post("/weapi/playlist/list", ["cat": .init(cat), "order": "hot", "limit": .init(limit), "offset": .init(offset), "total": true])["playlists"].arrayValue.map { Self.playlist($0) }
    }
    public func getTopLists(limit: Int = 8) async throws -> [PlaylistItem] {
        try await post("/weapi/toplist")["list"].arrayValue.prefix(max(0, limit)).map { Self.playlist($0) }
    }
    public func getPlaylistFirstTrackCover(playlistId: Int64) async throws -> String? {
        guard playlistId > 0 else { return nil }
        let response = try await post("/weapi/v6/playlist/detail", ["id": .init(playlistId), "n": 1, "s": 0])
        let url = Self.ensureHttps(response["playlist"]["tracks"][0]["al"]["picUrl"].stringValue)
        return url.isEmpty ? nil : url
    }
    public func getCollectedAlbums(limit: Int = 50) async throws -> [AlbumItem] {
        guard currentUser.isLoggedIn else { return [] }
        return try await post("/weapi/album/sublist", ["limit": .init(limit), "offset": 0, "total": true])["data"].arrayValue.map(Self.album)
    }
    public func getPersonalizedNewSongs(limit: Int = 10) async throws -> [TrackItem] {
        let data = try await post("/weapi/personalized/newsong", ["type": "recommend", "limit": .init(limit), "areaId": 0])
        return data["result"].arrayValue.enumerated().map {
            var track = Self.parseTrack($0.element["song"], index: $0.offset + 1)
            if track.coverUrl.isEmpty { track.coverUrl = Self.ensureHttps($0.element["picUrl"].stringValue) }; return track
        }
    }
    public func getLikedSongIds(userId: Int64) async throws -> Set<Int64> {
        guard userId > 0 else { return [] }
        return Set(try await post("/weapi/song/like/get", ["uid": .init(userId)])["ids"].arrayValue.map(\.int64Value))
    }
    public func toggleLikeSong(songId: Int64, like: Bool) async throws -> Bool {
        guard currentUser.isLoggedIn, songId > 0 else { return false }
        return try await post("/weapi/radio/like", ["alg": "itembased", "trackId": .init(songId), "like": .init(like), "time": "3"])["code"].intValue == 200
    }
    public func getPersonalFm() async throws -> [TrackItem] {
        let list = Self.tracks(try await optionalPost("/weapi/v1/radio/get")["data"])
        return list.isEmpty ? try await getPersonalizedNewSongs() : list
    }
    public func getDailyRecommendSongs() async throws -> [TrackItem] {
        Self.tracks(try await post("/weapi/v3/discovery/recommend/songs")["data"]["dailySongs"])
    }
    public func getPlaylistTracks(playlistId: Int64) async throws -> [TrackItem] {
        let playlist = try await post("/weapi/v6/playlist/detail", ["id": .init(playlistId), "n": 1000, "s": 8])["playlist"]
        let ids = playlist["trackIds"].arrayValue.map { $0["id"].int64Value }
        if ids.isEmpty { return Self.tracks(playlist["tracks"]) }
        let batches = stride(from: 0, to: ids.count, by: 500).map { Array(ids[$0..<min($0 + 500, ids.count)]) }
        // 最多四个请求同时在途，按原始歌单编号恢复顺序。
        let fetched = try await withThrowingTaskGroup(of: [TrackItem].self) { group in
            var next = 0; var result: [TrackItem] = []
            for _ in 0..<min(4, batches.count) {
                let batch = batches[next]; next += 1
                group.addTask { try await self.songDetails(batch) }
            }
            while let part = try await group.next() {
                result += part
                if next < batches.count {
                    let batch = batches[next]; next += 1
                    group.addTask { try await self.songDetails(batch) }
                }
            }
            return result
        }
        let lookup = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { lookup[$0] }.enumerated().map { index, value in var t = value; t.index = index + 1; return t }
    }
    private func songDetails(_ ids: [Int64]) async throws -> [TrackItem] {
        let c = try JSONValue.array(ids.map { ["id": .init($0)] }).jsonString()
        return Self.tracks(try await post("/weapi/v3/song/detail", ["c": .init(c)])["songs"])
    }
    public func getArtistFullDesc(artistId: Int64, fallbackBrief: String = "") async throws -> String {
        guard artistId > 0 else { return fallbackBrief }
        let root = try await optionalPost("/weapi/artist/desc", ["id": .init(artistId)])
        var parts = [root["briefDesc"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)]
        for entry in root["introduction"].arrayValue {
            let title = entry["ti"].stringValue; let text = entry["txt"].stringValue
            if !title.isEmpty && !text.isEmpty { parts.append("【\(title)】\n\(text)") }
        }
        let full = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return full.isEmpty ? fallbackBrief : full
    }
    public func getArtistAlbums(artistId: Int64, limit: Int = 15) async throws -> [AlbumItem] {
        guard artistId > 0 else { return [] }
        return try await post("/weapi/artist/albums/\(artistId)", ["limit": .init(limit), "offset": 0, "total": true])["hotAlbums"].arrayValue.map(Self.album)
    }
    public func searchAlbumIdByName(_ albumName: String, artistHint: String? = nil) async throws -> Int64 {
        let query = [albumName, artistHint ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        guard !query.isEmpty else { return 0 }
        return try await post("/api/cloudsearch/pc", ["s": .init(query), "type": 10, "limit": 3, "offset": 0], eapi: true)["result"]["albums"][0]["id"].int64Value
    }
    public func getAlbumTracks(albumId: Int64) async throws -> (albumName: String, coverUrl: String, artistName: String, tracks: [TrackItem]) {
        let root = try await post("/weapi/v1/album/\(albumId)")
        let al = root["album"]; let cover = Self.ensureHttps(al["picUrl"].stringValue)
        let songs = Self.tracks(root["songs"]).map { value in var t = value; if t.coverUrl.isEmpty { t.coverUrl = cover }; return t }
        return (al["name"].stringValue, cover, al["artist"]["name"].stringValue, songs)
    }
    public func getSearchSuggest(keyword: String) async throws -> SearchSuggestResult {
        var result = SearchSuggestResult()
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result }
        let root = try await post("/weapi/search/suggest/web", ["s": .init(keyword.trimmingCharacters(in: .whitespacesAndNewlines))])["result"]
        result.artists = root["artists"].arrayValue.prefix(4).map {
            ArtistSuggestion(id: $0["id"].int64Value, name: $0["name"].stringValue, avatarUrl: Self.ensureHttps(firstString($0["img1v1Url"], $0["picUrl"])))
        }
        result.songs = Self.tracks(.array(Array(root["songs"].arrayValue.prefix(4))))
        for name in result.artists.map(\.name) + result.songs.map(\.name) where !name.isEmpty && !result.keywords.contains(name) && result.keywords.count < 4 {
            result.keywords.append(name)
        }
        let missing = result.songs.filter { $0.id > 0 && $0.coverUrl.isEmpty }.map(\.id)
        if !missing.isEmpty {
            do {
                let full = try await songDetails(missing)
                for i in result.songs.indices {
                    guard let match = full.first(where: { $0.id == result.songs[i].id }) else { continue }
                    result.songs[i].coverUrl = match.coverUrl
                    if result.songs[i].durationMs <= 0 { result.songs[i].durationMs = match.durationMs }
                    if result.songs[i].album.isEmpty { result.songs[i].album = match.album }
                }
            } catch { try checkCancellation(error) }
        }
        return result
    }
    public func toggleFollowArtist(artistId: Int64, follow: Bool) async throws -> Bool {
        guard currentUser.isLoggedIn, artistId > 0 else { return false }
        return try await post(follow ? "/weapi/artist/sub" : "/weapi/artist/unsub", ["artistId": .init(artistId), "artistIds": .init("[\(artistId)]")])["code"].intValue == 200
    }
    public func getArtistDetail(artistId: Int64, fallbackName: String = "") async throws -> ArtistDetail {
        var id = artistId
        if id <= 0 && !fallbackName.isEmpty {
            id = try await optionalPost("/api/cloudsearch/pc", ["s": .init(fallbackName), "type": 100, "limit": 3, "offset": 0], eapi: true)["result"]["artists"][0]["id"].int64Value
        }
        let root: JSONValue = id > 0 ? try await optionalPost("/weapi/v1/artist/\(id)") : .null
        let a = root["artist"]
        return ArtistDetail(artistId: id, name: firstString(a["name"], .init(fallbackName)),
            avatarUrl: Self.ensureHttps(firstString(a["picUrl"], a["img1v1Url"])),
            briefDesc: a["briefDesc"].stringValue.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces),
            isFollowed: a["followed"].boolValue, hotSongs: Self.tracks(root["hotSongs"]))
    }
    public func searchSongs(keyword: String, limit: Int = 40) async throws -> [TrackItem] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        let numeric: JSONValue = ["s": .init(kw), "type": 1, "limit": .init(limit), "offset": 0, "total": true]
        let textual: JSONValue = ["s": .init(kw), "type": "1", "limit": .init(String(limit)), "offset": "0", "total": "true"]
        for (path, eapi) in [("/api/cloudsearch/pc", true), ("/weapi/cloudsearch/get/web", false), ("/weapi/search/get", false)] {
            let result = Self.tracks(try await optionalPost(path, eapi ? numeric : textual, eapi: eapi)["result"]["songs"])
            if !result.isEmpty { return result }
        }
        return []
    }
    public func getSongUrl(songId: Int64, quality: AudioQuality) async throws -> SongURL {
        let key = "\(songId)_\(quality.rawValue)"
        if let cached = urlCache[key], cached.expires > Date() { return cached.value }
        let generation = sessionGeneration
        let result = try await fetchSongURL(songId, quality)
        if result.url != nil && generation == sessionGeneration {
            if urlCache.count > 30 { urlCache.removeAll() }
            urlCache[key] = (result, Date().addingTimeInterval(720))
        }
        return result
    }
    private func fetchSongURL(_ songId: Int64, _ quality: AudioQuality) async throws -> SongURL {
        try await ensureGuestCookie()
        let chain: [AudioQuality]
        switch quality {
        case .master: chain = [.master, .hiRes, .lossless]
        case .spatial: chain = [.spatial, .lossless]
        case .hiRes: chain = [.hiRes, .lossless]
        default: chain = [quality]
        }
        let ids = JSONValue("[\(songId)]")
        for q in chain {
            let encoding = [.lossless, .hiRes, .spatial, .master].contains(q) ? "flac" : "mp3"
            let value = Self.extractSongURL(try await optionalPost("/api/song/enhance/player/url/v1", ["ids": ids, "level": .init(q.apiLevel), "encodeType": .init(encoding)], eapi: true))
            if value.url != nil { return value }
        }
        let v1 = Self.extractSongURL(try await optionalPost("/weapi/song/enhance/player/url/v1", ["ids": ids, "level": .init(quality.apiLevel), "encodeType": "mp3"]))
        if v1.url != nil { return v1 }
        for bitrate in [320000, 128000] {
            let value = Self.extractSongURL(try await optionalPost("/weapi/song/enhance/player/url", ["ids": ids, "br": .init(bitrate)]))
            if value.url != nil { return value }
        }
        if quality != .standard {
            return Self.extractSongURL(try await optionalPost("/weapi/song/enhance/player/url/v1", ["ids": ids, "level": "standard", "encodeType": "mp3"]))
        }
        return SongURL()
    }
    public func downloadAudioToTempFile(url: String, songId: Int64) async throws -> URL {
        try await downloadStream(http: http, paths: paths, urls: [url], songId: songId)
    }
    public func getLyrics(songId: Int64) async throws -> [LyricLine] {
        let root = try await post("/weapi/song/lyric", ["id": .init(songId), "lv": -1, "kv": -1, "tv": -1])
        return LrcParser.parse(root["lrc"]["lyric"].stringValue, root["tlyric"]["lyric"].stringValue)
    }
    public func getListenStats() async throws -> (level: Int, listenSongs: Int) {
        let detail: JSONValue = currentUser.isLoggedIn ? try await optionalPost("/weapi/v1/user/detail/\(currentUser.userId)") : .null
        var level = detail["level"].intValue
        if level == 0 { level = try await optionalPost("/weapi/user/level")["data"]["level"].intValue }
        return (level, detail["listenSongs"].intValue)
    }
    public func getListenRank(take: Int = 30, week: Bool = false) async throws -> [(track: TrackItem, playCount: Int)] {
        guard currentUser.isLoggedIn else { return [] }
        let root = try await post("/weapi/v1/play/record", ["uid": .init(currentUser.userId), "type": .init(week ? 1 : 0), "limit": .init(take), "offset": 0, "total": true])
        return root[week ? "weekData" : "allData"].arrayValue.map { (Self.parseTrack($0["song"]), $0["playCount"].intValue) }
            .filter { $0.0.id > 0 }.sorted { $0.1 > $1.1 }
    }
    public func scrobbleTrack(songId: Int64, sourceId: Int64, playedSeconds: Int) async throws -> Bool {
        guard currentUser.isLoggedIn, songId > 0, playedSeconds >= 10 else { return false }
        let logs: JSONValue = [["action": "play", "json": ["download": 0, "end": "playend", "id": .init(songId),
            "sourceId": .init(sourceId > 0 ? String(sourceId) : ""), "time": .init(playedSeconds), "type": "song", "wifi": 0, "source": "list"]]]
        return try await post("/weapi/feedback/weblog", ["logs": .init(try logs.jsonString())])["code"].intValue == 200
    }
    public nonisolated static func ensureHttps(_ url: String) -> String {
        url.lowercased().hasPrefix("http://") ? "https://" + url.dropFirst(7) : url
    }
    public nonisolated static func parseTrack(_ value: JSONValue, index: Int = 0) -> TrackItem {
        let artists = (value["ar"].isNull ? value["artists"] : value["ar"]).arrayValue.filter { !$0["name"].stringValue.isEmpty }
        let album = value["al"].isNull ? value["album"] : value["al"]
        var track = TrackItem(id: value["id"].int64Value, name: value["name"].stringValue,
            artists: artists.map { $0["name"].stringValue }.joined(separator: " / "), album: album["name"].stringValue,
            coverUrl: ensureHttps(album["picUrl"].stringValue), durationMs: (value["dt"].isNull ? value["duration"] : value["dt"]).int64Value, fee: value["fee"].intValue)
        let primary: JSONValue = artists.first(where: { $0["id"].int64Value > 0 }) ?? (artists.first ?? JSONValue.null)
        track.primaryArtistId = primary["id"].int64Value; track.primaryArtistName = primary["name"].stringValue
        track.artistList = artists.enumerated().map { ArtistRef(id: $0.element["id"].int64Value, name: $0.element["name"].stringValue, hasTrailingSeparator: $0.offset < artists.count - 1) }
        track.albumId = album["id"].int64Value; track.index = index
        return track
    }
    private nonisolated static func tracks(_ array: JSONValue) -> [TrackItem] { array.arrayValue.enumerated().map { parseTrack($0.element, index: $0.offset + 1) } }
    private nonisolated static func playlist(_ value: JSONValue, userId: Int64 = 0) -> PlaylistItem {
        var item = PlaylistItem(id: value["id"].int64Value, name: value["name"].stringValue,
            coverUrl: ensureHttps(firstString(value["coverImgUrl"], value["picUrl"])), playCount: value["playCount"].int64Value)
        item.trackCount = value["trackCount"].intValue; item.creatorName = value["creator"]["nickname"].stringValue
        item.description = value["description"].stringValue; item.updateFrequency = value["updateFrequency"].stringValue
        item.isMine = userId > 0 && value["creator"]["userId"].int64Value == userId
        return item
    }
    private nonisolated static func album(_ value: JSONValue) -> AlbumItem {
        var item = AlbumItem(); item.id = value["id"].int64Value; item.name = value["name"].stringValue
        item.coverUrl = ensureHttps(value["picUrl"].stringValue); item.size = value["size"].intValue
        item.artistName = firstString(value["artist"]["name"], value["artists"][0]["name"])
        item.publishTimeMs = (value["publishTime"].isNull ? value["subTime"] : value["publishTime"]).int64Value
        return item
    }
    private nonisolated static func extractSongURL(_ root: JSONValue) -> SongURL {
        for value in root["data"].arrayValue {
            let url = value["url"].stringValue
            guard let parsed = URL(string: url), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else { continue }
            var level = value["level"].stringValue
            let br = value["br"].intValue
            if level.isEmpty && br > 0 { level = br >= 900000 ? "lossless" : br >= 300000 ? "exhigh" : br >= 180000 ? "higher" : "standard" }
            return SongURL(url: url, level: level.isEmpty ? nil : level, size: value["size"].int64Value)
        }
        return SongURL()
    }
}
