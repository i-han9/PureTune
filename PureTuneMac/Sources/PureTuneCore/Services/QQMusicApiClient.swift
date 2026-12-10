import Foundation

public actor QQMusicApiClient {
    public let paths: AppPaths
    public private(set) var nickname = ""
    public private(set) var avatarUrl = ""
    public private(set) var isVip = false
    public private(set) var vipLabel = ""
    public private(set) var profileSyncedThisSession = false
    public private(set) var uin = "0"
    public private(set) var loginType = 2
    public var hasCookie: Bool { !(cookies["qm_keyst"] ?? cookies["qqmusic_key"] ?? "").isEmpty }
    private var encryptedUin = ""
    private var cookies: [String: String]
    private var qrsig: String?
    private var wxUuid: String?
    private let http: APIHTTPClient
    private var lyricCache: [String: [LyricLine]] = [:]
    private var fileMetaCache: [String: SongFileMeta] = [:]
    private static let musicu = "https://u.y.qq.com/cgi-bin/musicu.fcg"
    private static let wxAppId = "wx48db31d50e334801"
    private var encUin: String { encryptedUin.isEmpty ? cookies["qqmusic_uin"] ?? cookies["encrypt_uin"] ?? cookies["euin"] ?? uin : encryptedUin }

    public struct SongFileMeta: Codable, Hashable, Sendable {
        public var mediaMid: String
        public var sizeMaster: Int64
        public var sizeAtmos: Int64
        public var sizeHires: Int64
        public var sizeFlac: Int64
        public var size320: Int64
        public var size192Ogg: Int64
        public var size128: Int64
        public init(mediaMid: String, sizeMaster: Int64 = 0, sizeAtmos: Int64 = 0, sizeHires: Int64 = 0,
                    sizeFlac: Int64 = 0, size320: Int64 = 0, size192Ogg: Int64 = 0, size128: Int64 = 0) {
            self.mediaMid = mediaMid; self.sizeMaster = sizeMaster; self.sizeAtmos = sizeAtmos; self.sizeHires = sizeHires
            self.sizeFlac = sizeFlac; self.size320 = size320; self.size192Ogg = size192Ogg; self.size128 = size128
        }
    }
    public struct SongURL: Sendable, Equatable {
        public var url: String?
        public var actualQuality: AudioQuality?
        public var error: String?
        public init(url: String? = nil, actualQuality: AudioQuality? = nil, error: String? = nil) {
            self.url = url; self.actualQuality = actualQuality; self.error = error
        }
    }

    public init(paths: AppPaths = AppPaths(), transport: any HTTPTransport = URLSessionTransport()) {
        self.paths = paths
        let raw = (try? String(contentsOf: paths.qqCookie, encoding: .utf8)) ?? ""
        let savedCookies = Self.parseCookies(raw)
        let savedLoginType = savedCookies["wxuin"] == nil ? 2 : 1
        cookies = savedCookies
        uin = Self.normalizeUin(savedCookies["wxuin"] ?? savedCookies["uin"] ?? "0")
        loginType = savedLoginType
        http = APIHTTPClient(transport: transport, referer: "https://y.qq.com/", cookies: savedCookies, domain: ".qq.com")
        if !savedCookies.isEmpty, let profile = DiskStore.load(JSONValue.self, from: paths.qqProfile) {
            let savedAvatar = Self.normalizeImageUrl(profile["avatar"].stringValue)
            nickname = profile["nick"].stringValue
            avatarUrl = savedLoginType == 1 && savedAvatar.contains("q1.qlogo.cn") ? "" : savedAvatar
            encryptedUin = profile["encUin"].stringValue; isVip = profile["isVip"].boolValue
            vipLabel = profile["vipLabel"].stringValue
        }
    }
    @discardableResult
    public func saveCookieString(_ raw: String) async throws -> Bool {
        let parsed = Self.parseCookies(raw)
        guard !(parsed["qm_keyst"] ?? parsed["qqmusic_key"] ?? "").isEmpty else { return false }
        try await clearCookie()
        for (name, value) in parsed { await http.setCookie(name, value: value, domain: ".qq.com") }
        cookies = parsed; uin = Self.normalizeUin(parsed["wxuin"] ?? parsed["uin"] ?? "0"); loginType = parsed["wxuin"] == nil ? 2 : 1
        try await persistCookies()
        return true
    }
    public func clearCookie() async throws {
        await http.clearCookies(); cookies.removeAll(); qrsig = nil; wxUuid = nil
        uin = "0"; encryptedUin = ""; nickname = ""; avatarUrl = ""; loginType = 2
        isVip = false; vipLabel = ""; profileSyncedThisSession = false; lyricCache.removeAll(); fileMetaCache.removeAll()
        for url in [paths.qqCookie, paths.qqProfile] where FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    public func sessionCookies() async -> [String: String] { await http.cookies(for: Self.musicu) }
    private nonisolated static func parseCookies(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for part in raw.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty,
                  !pair.joined().contains(where: { $0.isNewline }), !pair[0].contains(" ") else { continue }
            result[pair[0]] = pair[1]
        }
        return result
    }
    private func persistCookies() async throws {
        cookies = await sessionCookies()
        let raw = cookies.keys.sorted().map { "\($0)=\(cookies[$0]!)" }.joined(separator: "; ")
        try DiskStore.write(Data(raw.utf8), to: paths.qqCookie, privateFile: true)
    }
    private func saveProfile() throws {
        let profile: JSONValue = ["nick": .init(nickname), "avatar": .init(avatarUrl), "encUin": .init(encryptedUin),
            "isVip": .init(isVip), "vipLabel": .init(vipLabel), "loginType": .init(loginType)]
        try DiskStore.save(profile, to: paths.qqProfile, privateFile: true)
    }
    public nonisolated static func normalizeUin(_ value: String) -> String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("o") { s.removeFirst() }
        s = String(s.drop(while: { $0 == "0" })); return s.isEmpty ? "0" : s
    }
    public nonisolated static func hash33(_ value: String, seed: Int32 = 0) -> String {
        var hash = UInt32(bitPattern: seed)
        // C# 的 char 为 UTF-16 码元，不能改为遍历 Unicode 标量。
        for unit in value.utf16 { hash = hash &* 33 &+ UInt32(unit) }
        return String(hash & 0x7fffffff)
    }
    private nonisolated static func extract(_ text: String, _ pattern: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return "" }
        return String(text[range])
    }
    private func postJSON(_ body: JSONValue) async throws -> JSONValue { try await http.json(Self.musicu, body: body) }
    public func androidEnvelope(module: String, method: String, param: JSONValue) -> JSONValue {
        var comm: JSONValue = ["ct": 11, "cv": 14090008, "v": 14090008, "chid": "10003505", "tmeAppID": "qqmusic",
            "qq": .init(uin), "uin": .init(uin), "authst": .init(cookies["qm_keyst"] ?? cookies["qqmusic_key"] ?? ""),
            "tmeLoginType": .init(loginType), "format": "json"]
        if let openid = cookies["wxopenid"], !openid.isEmpty { comm["openid"] = .init(openid) }
        return ["comm": comm, "req_1": ["module": .init(module), "method": .init(method), "param": param]]
    }
    public func publicEnvelope(module: String, method: String, param: JSONValue) -> JSONValue {
        if hasCookie { return androidEnvelope(module: module, method: method, param: param) }
        return ["comm": ["ct": 11, "cv": 0, "format": "json"], "req_1": ["module": .init(module), "method": .init(method), "param": param]]
    }
    public nonisolated static func webPublicEnvelope(module: String, method: String, param: JSONValue) -> JSONValue {
        ["comm": ["ct": 24, "cv": 0, "format": "json"], "req_1": ["module": .init(module), "method": .init(method), "param": param]]
    }
    private enum Envelope { case android, `public`, web }
    private func call(_ module: String, _ method: String, _ param: JSONValue = [:], envelope: Envelope = .public) async throws -> JSONValue {
        let body: JSONValue
        switch envelope {
        case .android:
            guard hasCookie else { throw MusicAPIError.notLoggedIn }
            body = androidEnvelope(module: module, method: method, param: param)
        case .public: body = publicEnvelope(module: module, method: method, param: param)
        case .web: body = Self.webPublicEnvelope(module: module, method: method, param: param)
        }
        let response = try await postJSON(body)
        let req = response["req_1"]
        guard !req.isNull else { throw MusicAPIError.invalidResponse }
        guard !req["code"].isNull, req["code"].intValue == 0 else { throw MusicAPIError.platformCode(req["code"].intValue) }
        return req["data"]
    }
    private func optionalCall(_ module: String, _ method: String, _ param: JSONValue = [:], envelope: Envelope = .public) async throws -> JSONValue {
        do { return try await call(module, method, param, envelope: envelope) }
        catch { try checkCancellation(error); return .null }
    }

    public func createLoginQr() async throws -> Data? {
        qrsig = nil
        let url = "https://ssl.ptlogin2.qq.com/ptqrshow?appid=716027609&e=2&l=M&s=3&d=72&v=4&t=\(Int64(Date().timeIntervalSince1970 * 1000))&daid=383&pt_3rd_aid=100497308"
        let response = try await http.request(url, referer: "https://xui.ptlogin2.qq.com/")
        qrsig = await http.cookies(for: url)["qrsig"]
        return response.data.isEmpty ? nil : response.data
    }
    public func pollQrLogin() async throws -> QqQrState {
        guard let qrsig, !qrsig.isEmpty else { return .init(status: .failed, message: "二维码未初始化，请刷新") }
        let url = "https://ssl.ptlogin2.qq.com/ptqrlogin?u1=" + queryEscape("https://graph.qq.com/oauth2.0/login_jump") +
            "&ptqrtoken=\(Self.hash33(qrsig))&ptredirect=0&h=1&t=1&g=1&from_ui=1&ptlang=2052&action=0-0-\(Int64(Date().timeIntervalSince1970 * 1000))" +
            "&js_ver=20102616&js_type=1&login_sig=&pt_uistyle=40&aid=716027609&daid=383&pt_3rd_aid=100497308&has_onekey=1"
        let response = try await http.request(url, referer: "https://xui.ptlogin2.qq.com/")
        let text = String(decoding: response.data, as: UTF8.self)
        switch Self.extract(text, #"ptuiCB\('([0-9]+)'"#) {
        case "66": return .init(status: .waiting, message: "请使用手机 QQ 扫码")
        case "67": return .init(status: .scanned, message: "已扫码，请在手机上确认登录")
        case "65": return .init(status: .expired, message: "二维码已过期")
        case "0":
            let checkURL = Self.extract(text, #"ptuiCB\('0','0','([^']+)'"#)
            let success = try await completeLogin(checkSigUrl: checkURL)
            return .init(status: success ? .success : .failed, message: success ? "登录成功" : "换取 QQ 音乐登录态失败")
        default: return .init(status: .failed, message: "无法识别的登录状态")
        }
    }
    private func completeLogin(checkSigUrl: String) async throws -> Bool {
        guard let host = URL(string: checkSigUrl)?.host, host == "qq.com" || host.hasSuffix(".qq.com") else { return false }
        _ = try await http.request(checkSigUrl)
        let graphCookies = await http.cookies(for: "https://graph.qq.com")
        let musicCookies = await sessionCookies()
        guard let pSkey = graphCookies["p_skey"] ?? musicCookies["p_skey"], !pSkey.isEmpty else { return false }
        let gtk = Self.hash33(pSkey, seed: 5381)
        let account = Self.normalizeUin(graphCookies["p_uin"] ?? musicCookies["uin"] ?? uin)
        let form = ["response_type": "code", "client_id": "100497308",
            "redirect_uri": "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F",
            "scope": "get_user_info,get_app_friends", "state": "state", "switch": "", "from_ptlogin": "1", "src": "1",
            "update_auth": "1", "openapi": "1010", "g_tk": gtk, "auth_time": String(Int64(Date().timeIntervalSince1970 * 1000)),
            "ui": UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()]
        let authorization = try await http.request("https://graph.qq.com/oauth2.0/authorize", method: "POST", body: formData(form),
            contentType: "application/x-www-form-urlencoded", referer: "https://graph.qq.com/", followRedirects: false)
        let code = URLComponents(string: authorization.header("Location") ?? "")?.queryItems?.first { $0.name == "code" }?.value ?? ""
        guard !code.isEmpty else { return false }
        let body: JSONValue = ["comm": ["g_tk": .init(gtk), "uin": .init(account), "format": "json", "ct": 24, "cv": 0],
            "req_1": ["module": "QQConnectLogin.LoginServer", "method": "QQLogin", "param": ["code": .init(code)]]]
        let root = try await postJSON(body)
        guard root["req_1"]["code"] == 0 else { return false }
        try await persistCookies(); uin = account; loginType = 2; try saveProfile()
        return hasCookie
    }
    public func createWeChatLoginQr() async throws -> Data? {
        wxUuid = nil
        let page = "https://open.weixin.qq.com/connect/qrconnect?appid=\(Self.wxAppId)&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%3D2%26surl%3Dhttps%253A%252F%252Fy.qq.com%252F&response_type=code&scope=snsapi_login&state=STATE"
        let response = try await http.request(page)
        let uuid = Self.extract(String(decoding: response.data, as: UTF8.self), #"/connect/qrcode/([0-9A-Za-z_-]+)"#)
        guard !uuid.isEmpty else { return nil }
        wxUuid = uuid
        let png = try await http.request("https://open.weixin.qq.com/connect/qrcode/\(uuid)").data
        return png.isEmpty ? nil : png
    }
    public func pollWeChatQrLogin() async throws -> QqQrState {
        guard let wxUuid else { return .init(status: .failed, message: "微信二维码未初始化，请刷新") }
        let response: HTTPResponse
        do { response = try await http.request("https://lp.open.weixin.qq.com/connect/l/qrconnect?uuid=\(queryEscape(wxUuid))&_=\(Int64(Date().timeIntervalSince1970 * 1000))") }
        catch let error as URLError where error.code == .timedOut { return .init(status: .waiting, message: "请使用手机微信扫码") }
        let text = String(decoding: response.data, as: UTF8.self)
        let code = Self.extract(text, #"wx_errcode\s*=\s*([0-9]+)"#)
        switch code {
        case "404": return .init(status: .scanned, message: "已扫码，请在手机微信上确认登录")
        case "402", "403": return .init(status: .expired, message: "微信二维码已过期")
        case "405":
            let wxCode = Self.extract(text, #"wx_code\s*=\s*'([^']*)'"#)
            let success = !wxCode.isEmpty ? try await completeWeChatLogin(wxCode) : false
            return .init(status: success ? .success : .failed, message: success ? "微信登录成功" : "微信换取 QQ 音乐票据失败")
        default: return .init(status: .waiting, message: "请使用手机微信扫码")
        }
    }
    private func completeWeChatLogin(_ code: String) async throws -> Bool {
        let body: JSONValue = ["comm": ["tmeAppID": "qqmusic", "tmeLoginType": 1, "ct": 11, "cv": 14090008, "v": 14090008, "format": "json"],
            "req_1": ["module": "music.login.LoginServer", "method": "Login", "param": ["code": .init(code),
                "strAppid": .init(Self.wxAppId), "musicid": 0, "musickey": "", "refresh_key": "", "loginMode": 1]]]
        let response = try await postJSON(body)
        guard response["req_1"]["code"] == 0 else { return false }
        let data = response["req_1"]["data"]
        for (cookieName, field) in [("qm_keyst", "musickey"), ("qqmusic_key", "musickey"), ("wxuin", "musicid"),
                                    ("uin", "musicid"), ("wxopenid", "openid"), ("wxunionid", "unionid")] {
            let value = data[field].stringValue
            if !value.isEmpty { await http.setCookie(cookieName, value: value, domain: ".qq.com") }
        }
        uin = Self.normalizeUin(data["musicid"].stringValue); nickname = data["nick"].stringValue
        avatarUrl = Self.normalizeImageUrl(data["headimgurl"].stringValue); loginType = 1
        try await persistCookies(); try saveProfile()
        return hasCookie
    }

    @discardableResult
    public func loadProfile() async throws -> Bool {
        guard hasCookie else { return false }
        let info = try await optionalCall("music.UnifiedHomepage.UnifiedHomepageSrv", "GetHomepageHeader")["Info"]
        let base = info["BaseInfo"]
        if !base["Name"].stringValue.isEmpty { nickname = base["Name"].stringValue }
        let avatar = firstString(base["Avatar"], base["BigAvatar"])
        if !avatar.isEmpty { avatarUrl = Self.normalizeImageUrl(avatar) }
        if !base["EncryptedUin"].stringValue.isEmpty { encryptedUin = base["EncryptedUin"].stringValue }
        if !info.isNull { let vip = Self.parseVip(info); isVip = vip.isVip; vipLabel = vip.label }
        if nickname.isEmpty || avatarUrl.isEmpty {
            let fallback = try await optionalCall("music.UserInfo.userInfoServer", "GetLoginUserInfo")["info"]
            if nickname.isEmpty { nickname = fallback["nick"].stringValue }
            if avatarUrl.isEmpty { avatarUrl = Self.normalizeImageUrl(fallback["logo"].stringValue) }
        }
        if nickname.isEmpty || avatarUrl.isEmpty {
            findProfileFields(try await optionalCall("music.homepage.HomepageShareSvr", "GetMusicBusinessCard", ["EncUin": .init(encUin)]))
        }
        if avatarUrl.isEmpty, loginType == 2, (5...12).contains(uin.count), uin.allSatisfy(\.isNumber) {
            avatarUrl = "https://q1.qlogo.cn/g?b=qq&nk=\(uin)&s=140"
        }
        profileSyncedThisSession = true
        if !nickname.isEmpty || !avatarUrl.isEmpty || !encryptedUin.isEmpty { try saveProfile(); return true }
        return false
    }
    public nonisolated static func parseVip(_ info: JSONValue) -> (isVip: Bool, label: String) {
        var label = ""
        let modern = info["NewIconInfo"]["iconlist"].arrayValue
        for icon in modern + info["Icons"].arrayValue {
            let url = firstString(icon["srcUrl"], icon["IconURL"]).lowercased()
            if !icon["GreyURL"].stringValue.isEmpty || ["grey", "_g.", "bookvip", "/audio/"].contains(where: url.contains) { continue }
            let help = icon["Helptxt"].stringValue; let text = help + icon["Tips"].stringValue
            if text.contains("超级会员") || text.contains("黑钻") || url.contains("svip") { return (true, help.isEmpty ? "超级会员" : help) }
            if text.contains("绿钻") || text.contains("付费音乐包") || url.contains("/vip/") || url.contains("greenvip") {
                if label.isEmpty { label = help.isEmpty ? "绿钻 VIP" : help }
            }
        }
        return (!label.isEmpty, label)
    }
    private func findProfileFields(_ value: JSONValue) {
        for (key, child) in value.objectValue {
            let k = key.lowercased(); let text = child.stringValue
            if nickname.isEmpty, ["nick", "nickname"].contains(k), !text.isEmpty { nickname = text }
            if avatarUrl.isEmpty, ["headurl", "avatar"].contains(k), !text.isEmpty { avatarUrl = Self.normalizeImageUrl(text) }
            if ["supervip", "svip", "issupervip"].contains(k), child.boolValue { isVip = true; vipLabel = "超级会员" }
            else if ["vip", "isvip", "greenvip", "vipflag", "viplevel", "greendiamond"].contains(k), child.boolValue {
                isVip = true; if vipLabel.isEmpty { vipLabel = "绿钻 VIP" }
            }
            findProfileFields(child)
        }
        for child in value.arrayValue { findProfileFields(child) }
    }

    private func smartbox(_ keyword: String) async throws -> JSONValue {
        try await http.json("https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?key=\(queryEscape(keyword.trimmingCharacters(in: .whitespacesAndNewlines)))&format=json")["data"]
    }
    public func searchSongs(keyword: String, limit: Int = 40) async throws -> [TrackItem] {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, limit > 0 else { return [] }
        let data = try await smartbox(keyword)
        let songs = data["song"]["itemlist"].arrayValue.filter { !$0["mid"].stringValue.isEmpty }
        var result: [TrackItem] = []; var seen: Set<String> = []
        if !songs.isEmpty {
            var batch: JSONValue = ["comm": ["ct": 11, "cv": 14090008, "format": "json"]]
            for (i, song) in songs.enumerated() {
                batch["req_\(i)"] = ["module": "music.pf_song_detail_svr", "method": "get_song_detail_yqq", "param": ["song_mid": song["mid"], "song_id": 0]]
            }
            do {
                let details = try await postJSON(batch)
                for i in songs.indices {
                    if let track = mapSong(details["req_\(i)"]["data"]["track_info"]), seen.insert(track.externalId).inserted { result.append(track) }
                }
            } catch { try checkCancellation(error) }
            for song in songs where seen.insert(song["mid"].stringValue).inserted {
                var track = TrackItem(id: Self.negativeID(Self.stableHash(song["mid"].stringValue)), source: .qq,
                    externalId: song["mid"].stringValue, name: song["name"].stringValue, artists: song["singer"].stringValue)
                track.primaryArtistName = track.artists; result.append(track)
            }
        }
        if result.count < limit, let singer = data["singer"]["itemlist"].arrayValue.first,
           !singer["mid"].stringValue.isEmpty,
           let info = try await getArtistInfo(singerMid: singer["mid"].stringValue, hotSongCount: min(35, limit)) {
            for track in info.hotSongs where seen.insert(track.externalId).inserted { result.append(track) }
        }
        return Array(result.prefix(limit))
    }
    public func searchArtists(keyword: String, fallbackTracks: [TrackItem] = [], limit: Int = 6) async throws -> [ArtistSuggestion] {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, limit > 0 else { return [] }
        var result: [ArtistSuggestion] = []; var seen: Set<String> = []
        do {
            let data = try await smartbox(keyword)
            for singer in data["singer"]["itemlist"].arrayValue {
                let mid = singer["mid"].stringValue; let name = singer["name"].stringValue
                guard !mid.isEmpty, !name.isEmpty, seen.insert(mid).inserted else { continue }
                result.append(ArtistSuggestion(id: Self.negativeID(Self.stableHash(mid)), source: .qq, externalId: mid, name: name,
                    avatarUrl: Self.normalizeImageUrl(firstString(singer["pic"], .init(Self.artistCover(mid))))))
            }
        } catch { try checkCancellation(error) }
        for track in fallbackTracks where !track.externalArtistId.isEmpty && !track.primaryArtistName.isEmpty && seen.insert(track.externalArtistId).inserted {
            result.append(ArtistSuggestion(id: Self.negativeID(Self.stableHash(track.externalArtistId)), source: .qq,
                externalId: track.externalArtistId, name: track.primaryArtistName, avatarUrl: Self.artistCover(track.externalArtistId)))
        }
        return Array(result.prefix(limit))
    }
    public func getLyrics(songMid: String, songId: Int64 = 0) async throws -> [LyricLine] {
        guard !songMid.isEmpty else { return [] }
        if let cached = lyricCache[songMid] { return cached }
        var id = songId
        if id <= 0 { id = try await optionalCall("music.pf_song_detail_svr", "get_song_detail_yqq", ["song_mid": .init(songMid), "song_id": 0])["track_info"]["id"].int64Value }
        var lyric = ""; var translation = ""
        if id > 0 {
            let data = try await optionalCall("music.musichallSong.PlayLyricInfo", "GetPlayLyricInfo",
                ["songMID": .init(songMid), "songID": .init(id), "trans": 1, "roma": 0, "qrc": 0, "lrc_t": 0, "trans_t": 0, "type": 0], envelope: .web)
            lyric = data["lyric"].stringValue; translation = data["trans"].stringValue
        }
        if lyric.isEmpty {
            let data = try await http.json("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(queryEscape(songMid))&format=json&nobase64=0")
            lyric = data["lyric"].stringValue; if translation.isEmpty { translation = data["trans"].stringValue }
        }
        let result = LrcParser.parse(Self.decodeBase64Lrc(lyric), Self.decodeBase64Lrc(translation))
        if !result.isEmpty {
            if lyricCache.count >= 40 { lyricCache.removeAll() }; lyricCache[songMid] = result
        }
        return result
    }
    public nonisolated static func decodeBase64Lrc(_ value: String) -> String {
        let clean = value.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let data = Data(base64Encoded: clean), let text = String(data: data, encoding: .utf8) else { return "" }
        return decodeHTMLEntities(text)
    }
    public nonisolated static func decodeHTMLEntities(_ value: String) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00a0}",
            "copy": "©", "reg": "®", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”"]
        guard let regex = try? NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#X[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);"#) else { return value }
        var result = value
        for match in regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).reversed() {
            guard let body = Range(match.range(at: 1), in: value), let whole = Range(match.range, in: result) else { continue }
            let entity = String(value[body]); var decoded = named[entity]
            if entity.hasPrefix("#") {
                let hex = entity.lowercased().hasPrefix("#x")
                if let scalar = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10).flatMap(UnicodeScalar.init) { decoded = String(scalar) }
            }
            if let decoded { result.replaceSubrange(whole, with: decoded) }
        }
        return result
    }
    public func resolveSongFileMeta(songMid: String, mediaMidHint: String? = nil) async throws -> SongFileMeta? {
        if let cached = fileMetaCache[songMid] { return cached }
        let file = try await optionalCall("music.pf_song_detail_svr", "get_song_detail_yqq", ["song_mid": .init(songMid), "song_id": 0])["track_info"]["file"]
        if !file.isNull {
            let mid = firstString(file["media_mid"], file["strMediaMid"], .init(mediaMidHint ?? ""), .init(songMid))
            let meta = Self.parseSongFileMeta(file, mediaMid: mid); cacheMeta(songMid, meta); return meta
        }
        if let hint = mediaMidHint, !hint.isEmpty { return SongFileMeta(mediaMid: hint, sizeFlac: 1, size320: 1, size128: 1) }
        return nil
    }
    public nonisolated static func parseSongFileMeta(_ file: JSONValue, mediaMid: String) -> SongFileMeta {
        SongFileMeta(mediaMid: mediaMid, sizeMaster: file["size_new"][0].int64Value,
            sizeAtmos: max(file["size_new"][1].int64Value, file["size_new"][2].int64Value), sizeHires: file["size_hires"].int64Value,
            sizeFlac: file["size_flac"].int64Value, size320: file["size_320mp3"].int64Value,
            size192Ogg: file["size_192ogg"].int64Value, size128: file["size_128mp3"].int64Value)
    }
    private func cacheMeta(_ mid: String, _ meta: SongFileMeta) {
        if fileMetaCache.count > 500 { fileMetaCache.removeAll() }; fileMetaCache[mid] = meta
    }
    public nonisolated static func qualityCandidates(quality: AudioQuality, mediaMid: String, meta: SongFileMeta?, isVip: Bool, isSuperVip: Bool) -> [String?] {
        var prefixes: [(String, Bool)] = []
        if quality == .master { prefixes.append(("AI00", isSuperVip && (meta?.sizeMaster ?? 0) > 0)) }
        if quality == .spatial { prefixes.append(("Q000", isSuperVip && (meta?.sizeAtmos ?? 0) > 0)) }
        if [.master, .hiRes].contains(quality) { prefixes.append(("RS01", isVip && (meta?.sizeHires ?? 0) > 0)) }
        if [.master, .spatial, .hiRes, .lossless].contains(quality) { prefixes.append(("F000", meta == nil || meta!.sizeFlac > 0)) }
        if quality != .standard {
            prefixes += [("M800", meta == nil || meta!.size320 > 0), ("O600", (meta?.size192Ogg ?? 0) > 0)]
        }
        prefixes += [("M500", meta == nil || meta!.size128 > 0), ("C400", true)]
        return prefixes.filter(\.1).map { prefix, _ -> String? in
            let ext = ["AI00", "Q000", "RS01", "F000"].contains(prefix) ? "flac" : prefix == "O600" ? "ogg" : prefix == "C400" ? "m4a" : "mp3"
            return "\(prefix)\(mediaMid).\(ext)"
        } + [nil]
    }
    public func getSongUrl(songMid: String, quality: AudioQuality, mediaMidHint: String? = nil) async throws -> SongURL {
        guard !songMid.isEmpty else { return .init(error: "缺少 QQ 音乐歌曲标识") }
        let meta = try await resolveSongFileMeta(songMid: songMid, mediaMidHint: mediaMidHint)
        let mid = firstString(.init(meta?.mediaMid ?? ""), .init(mediaMidHint ?? ""), .init(songMid))
        let candidates = Self.qualityCandidates(quality: quality, mediaMid: mid, meta: meta, isVip: isVip,
            isSuperVip: isVip && (vipLabel.contains("超级") || vipLabel.contains("黑钻")))
        var lastResult = 0
        if hasCookie {
            for file in candidates {
                let result = try await requestVkey(songMid, filename: file, web: false)
                if let url = result.url {
                    if let file, ["AI00", "Q000", "RS01"].contains(where: file.hasPrefix) {
                        do {
                            let response = try await http.request(url, method: "HEAD")
                            if !(200..<300).contains(response.statusCode) { continue }
                        } catch { try checkCancellation(error); continue }
                    }
                    return .init(url: url, actualQuality: Self.inferQualityFromUrl(url))
                }
                lastResult = result.result
                if lastResult == -1314 { break }
            }
        }
        let auto = try await requestVkey(songMid, filename: nil, web: !hasCookie)
        if let url = auto.url { return .init(url: url, actualQuality: Self.inferQualityFromUrl(url)) }
        if lastResult == 0 { lastResult = auto.result }
        for file in [nil, "M800\(mid).mp3", "M500\(mid).mp3", "C400\(mid).m4a"] as [String?] {
            let result = try await requestVkey(songMid, filename: file, web: true)
            if let url = result.url { return .init(url: url, actualQuality: Self.inferQualityFromUrl(url)) }
            if lastResult == 0 { lastResult = result.result }
        }
        if !hasCookie { return .init(error: "QQ 音乐该曲需要登录 QQ 音乐账号（或绿钻 VIP）才能播放") }
        return .init(error: lastResult == 104003 ? "QQ 音乐未下发明文直链（可能需要绿钻 VIP，或该已购版权曲仅限官方 App 加密格式播放）"
            : lastResult == -1314 ? "QQ 音乐提示版权受限，无法播放" : "QQ 音乐没有返回可播放地址（可能需要会员或该曲已下架）")
    }
    private func requestVkey(_ songMid: String, filename: String?, web: Bool) async throws -> (url: String?, result: Int) {
        var param: JSONValue = ["guid": "10000", "songmid": [.init(songMid)], "songtype": [0], "uin": .init(hasCookie ? uin : "0"), "loginflag": 1, "platform": "20"]
        if let filename { param["filename"] = [.init(filename)] }
        do {
            var body = web ? Self.webPublicEnvelope(module: "vkey.GetVkeyServer", method: "CgiGetVkey", param: param)
                : androidEnvelope(module: "vkey.GetVkeyServer", method: "CgiGetVkey", param: param)
            if web { body["comm"]["uin"] = .init(hasCookie ? uin : "0") }
            let response = try await postJSON(body)
            let req = response["req_1"]; let data = req["data"]
            var result = req["code"].isNull ? response["code"].intValue : req["code"].intValue
            for info in data["midurlinfo"].arrayValue {
                if !info["result"].isNull { result = info["result"].intValue }
                let purl = info["purl"].stringValue
                guard !purl.isEmpty else { continue }
                let url: String
                if purl.lowercased().hasPrefix("https://") || purl.lowercased().hasPrefix("http://") { url = purl }
                else {
                    let sips = data["sip"].arrayValue.map(\.stringValue).filter { !$0.isEmpty }
                    let sip = sips.first(where: { $0.hasPrefix("https://") }) ?? sips.first ?? "https://dl.stream.qqmusic.qq.com/"
                    url = sip + purl
                }
                guard let parsed = URL(string: url), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else { continue }
                return (url, result)
            }
            return (nil, result)
        } catch { try checkCancellation(error); return (nil, 0) }
    }
    public nonisolated static func inferQualityFromUrl(_ url: String) -> AudioQuality {
        let s = url.uppercased()
        if s.contains("AI00") { return .master }
        if s.contains("Q000") || s.contains("Q001") { return .spatial }
        if s.contains("RS01") { return .hiRes }
        if s.contains("F000") || s.contains(".FLAC") { return .lossless }
        if s.contains("M800") || s.contains("O600") { return .exHigh }
        return .standard
    }
    public func downloadAudioToTempFile(url: String, songId: Int64) async throws -> URL {
        var urls = [url]
        if var parts = URLComponents(string: url), ["http", "https"].contains(parts.scheme?.lowercased() ?? "") {
            parts.scheme = parts.scheme == "https" ? "http" : "https"
            if let alternate = parts.url?.absoluteString { urls.append(alternate) }
            // 只对 QQ 官方流媒体地址替换镜像，保留原始签名参数。
            if let host = parts.host, host == "qq.com" || host.hasSuffix(".qq.com") {
                parts.scheme = "https"; parts.host = "ws.stream.qqmusic.qq.com"; parts.port = nil
                if let mirror = parts.url?.absoluteString, !urls.contains(mirror) { urls.append(mirror) }
            }
        }
        return try await downloadStream(http: http, paths: paths, urls: urls, songId: songId)
    }
    public func mapSong(_ value: JSONValue) -> TrackItem? {
        let mid = firstString(value["songmid"], value["mid"])
        guard !mid.isEmpty else { return nil }
        let file = value["file"]; let media = firstString(file["media_mid"], file["strMediaMid"])
        if !media.isEmpty { cacheMeta(mid, Self.parseSongFileMeta(file, mediaMid: media)) }
        let singers = value["singer"].arrayValue.filter { !$0["name"].stringValue.isEmpty }
        let albumMid = firstString(value["album"]["mid"], value["albummid"])
        let id = value["id"].isNull ? value["songid"].int64Value : value["id"].int64Value
        let pay = value["pay"]; let fee = (pay["pay_play"].isNull ? pay["payplay"] : pay["pay_play"]).intValue == 1
        var track = TrackItem(id: Self.negativeID(id > 0 ? id : Self.stableHash(mid)), source: .qq, externalId: mid,
            name: firstString(value["name"], value["songname"]), artists: singers.map { $0["name"].stringValue }.joined(separator: " / "),
            album: firstString(value["album"]["name"], value["albumname"]), coverUrl: Self.albumCover(albumMid), durationMs: value["interval"].int64Value * 1000, fee: fee ? 1 : 0)
        track.mediaMid = media; track.externalAlbumId = albumMid
        track.externalArtistId = singers.first?["mid"].stringValue ?? ""; track.primaryArtistName = singers.first?["name"].stringValue ?? ""
        track.artistList = singers.enumerated().map { ArtistRef(name: $0.element["name"].stringValue, externalId: $0.element["mid"].stringValue, hasTrailingSeparator: $0.offset < singers.count - 1) }
        return track
    }
    private nonisolated static func stableHash(_ value: String) -> Int64 {
        value.utf16.reduce(Int64(17)) { $0 &* 31 &+ Int64($1) }
    }
    private nonisolated static func negativeID(_ value: Int64) -> Int64 { value > 0 ? -value : value == 0 ? -1 : value }
    public nonisolated static func normalizeImageUrl(_ url: String) -> String { NeteaseApiClient.ensureHttps(url) }
    private nonisolated static func albumCover(_ mid: String) -> String { mid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(mid).jpg" }
    private nonisolated static func artistCover(_ mid: String) -> String { mid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T001R300x300M000\(mid).jpg" }

    public func getUserPlaylists() async throws -> [PlaylistItem] {
        guard hasCookie else { return [] }
        var result: [PlaylistItem] = []
        let own = try await optionalCall("music.musicasset.PlaylistBaseRead", "GetPlaylistByUin", ["uin": .init(uin)], envelope: .android)
        for p in own["v_playlist"].arrayValue {
            let kind = p["dirId"].intValue; let tid = p["tid"].int64Value; let name = p["dirName"].stringValue
            guard kind == 201 || !name.isEmpty else { continue }
            if nickname.isEmpty { nickname = p["nick"].stringValue; try saveProfile() }
            var item = PlaylistItem(id: kind == 201 ? -1 : Self.negativeID(tid == 0 ? Self.stableHash(name) : tid),
                name: kind == 201 ? "我喜欢的音乐" : name, source: .qq, coverUrl: Self.normalizeImageUrl(firstString(p["bigpicUrl"], p["picUrl"])))
            item.externalId = kind == 201 ? "liked" : String(tid); item.externalKind = kind
            item.trackCount = p["songNum"].intValue; item.isMine = true; result.append(item)
        }
        let fav = try await optionalCall("music.musicasset.PlaylistFavRead", "CgiGetPlaylistFavInfo", ["uin": .init(encUin), "offset": 0, "size": 100], envelope: .android)
        for p in fav["v_list"].arrayValue {
            let tid = p["tid"].int64Value; let name = p["name"].stringValue
            guard tid != 0, !name.isEmpty else { continue }
            var item = PlaylistItem(id: Self.negativeID(tid), name: name, source: .qq, coverUrl: Self.normalizeImageUrl(firstString(p["logo"], p["albumPicUrl"])))
            item.externalId = String(tid); item.externalKind = p["dirType"].intValue; item.trackCount = p["songnum"].intValue
            item.creatorName = p["nickname"].stringValue; result.append(item)
        }
        var seen: Set<String> = []
        let unique = result.filter { seen.insert($0.externalId).inserted }
        return unique.filter { $0.externalId == "liked" } + unique.filter { $0.externalId != "liked" }
    }
    private func playlistParam(_ externalId: String, dirId: Int, begin: Int, count: Int) -> JSONValue {
        let liked = externalId.lowercased() == "liked" || dirId == 201
        return ["disstid": .init(liked ? 0 : Int64(externalId) ?? 0), "dirid": .init(liked ? 201 : dirId), "tag": true,
            "song_begin": .init(begin), "song_num": .init(count), "userinfo": true, "orderlist": true, "enc_host_uin": .init(encUin)]
    }
    public func getPlaylistSongs(externalId: String, dirId: Int = 0) async throws -> [TrackItem] {
        var result: [TrackItem] = []; var begin = 0; var previousPage: [String] = []
        while true {
            try Task.checkCancellation()
            let data = try await call("music.srfDissInfo.DissInfo", "CgiGetDiss", playlistParam(externalId, dirId: dirId, begin: begin, count: 100), envelope: .android)
            let raw = data["songlist"].arrayValue
            let page = raw.compactMap(mapSong)
            let identities = page.map(\.identity)
            // 服务端重复返回同页时显式报错，避免无限翻页或静默交付不完整歌单。
            if begin > 0 && !identities.isEmpty && identities == previousPage { throw MusicAPIError.invalidResponse }
            previousPage = identities; result += page
            let total = data["total_song_num"].intValue
            if raw.isEmpty { if total > begin { throw MusicAPIError.invalidResponse }; break }
            begin += raw.count
            if total > 0 && begin >= total { break }
            if total <= 0 && raw.count < 100 { break }
        }
        return result.enumerated().map { i, value in var t = value; t.index = i + 1; return t }
    }
    public func getPlaylistFirstSongCover(externalId: String, dirId: Int = 0) async throws -> String? {
        var param = playlistParam(externalId, dirId: dirId, begin: 0, count: 3)
        param["tag"] = false; param["userinfo"] = false
        let data = try await call("music.srfDissInfo.DissInfo", "CgiGetDiss", param, envelope: .android)
        return data["songlist"].arrayValue.compactMap(mapSong).map(\.coverUrl).first { !$0.isEmpty }
    }
    public func setSongLiked(songId: Int64, songType: Int = 0, liked: Bool) async throws -> Bool {
        guard songId > 0 else { return false }
        let param: JSONValue = ["dirId": 201, "tid": 0, "bFmtUtf8": true, "v_songInfo": [["songId": .init(songId), "songType": .init(songType)]]]
        let data = try await call("music.musicasset.PlaylistDetailWrite", liked ? "AddSonglist" : "DelSonglist", param, envelope: .android)
        return data["retCode"].intValue == 0
    }
    public func getRecommendPlaylists(size: Int = 14, from: Int = 0) async throws -> [PlaylistItem] {
        let data = try await call("music.playlist.PlaylistSquare", "GetRecommendFeed", ["From": .init(from), "Size": .init(size)])
        return data["List"].arrayValue.compactMap { wrapper in
            let b = wrapper["Playlist"]["basic"]; let tid = b["tid"].int64Value; let name = b["title"].stringValue
            guard tid != 0, !name.isEmpty else { return nil }
            var p = PlaylistItem(id: Self.negativeID(tid), name: name, source: .qq,
                coverUrl: Self.normalizeImageUrl(firstString(b["cover"]["big_url"], b["cover"]["default_url"])), playCount: b["play_cnt"].int64Value)
            p.externalId = String(tid); p.trackCount = b["song_cnt"].intValue; p.creatorName = b["creator"]["nick"].stringValue
            return p
        }
    }
    public func getNewSongs(type: Int = 5) async throws -> [TrackItem] {
        try await call("newsong.NewSongServer", "get_new_song_info", ["type": .init(type)])["songlist"].arrayValue.compactMap(mapSong)
    }
    public func getRadarSongs(page: Int = 1, seeds: [Int64] = []) async throws -> [TrackItem] {
        let data = try await call("music.recommend.TrackRelationServer", "GetRadarSong", ["Page": .init(page), "ReqType": 0, "FavSongs": [], "EntranceSongs": .array(seeds.map { JSONValue.integer($0) })])
        var seen: Set<String> = []
        return data["VecSongs"].arrayValue.compactMap { mapSong($0["Track"]) }.filter { seen.insert($0.externalId).inserted }
    }
    public func getDailyRecommend() async throws -> [TrackItem] {
        guard hasCookie else { return [] }
        return try await call("music.srfDissInfo.aiDissInfo", "uniform_get_Dissinfo", ["dirid": 202, "optype": 3, "tag": 1, "userinfo": 0, "pic_dpi": 300])["songlist"].arrayValue.compactMap(mapSong)
    }
    public func getChartSongs(topId: Int, offset: Int = 0, num: Int = 50) async throws -> [TrackItem] {
        try await call("musicToplist.ToplistInfoServer", "GetDetail", ["topId": .init(topId), "offset": .init(offset), "num": .init(num)])["songInfoList"].arrayValue.compactMap(mapSong)
    }
    public func getArtistInfo(singerMid: String, hotSongCount: Int = 50) async throws -> QqArtistInfo? {
        guard !singerMid.isEmpty else { return nil }
        let data = try await call("music.web_singer_info_svr", "get_singer_detail_info", ["sort": 5, "singermid": .init(singerMid), "sin": 0, "num": .init(max(1, min(60, hotSongCount)))])
        guard !data.isNull else { return nil }
        var result = QqArtistInfo(); let singer = data["singer_info"]
        result.mid = firstString(singer["mid"], .init(singerMid)); result.id = singer["id"].int64Value
        result.name = firstString(singer["name"], .init(result.mid)); result.fans = singer["fans"].int64Value
        result.brief = data["singer_brief"].stringValue; result.songCount = data["total_song"].intValue; result.albumCount = data["total_album"].intValue
        result.hotSongs = data["songlist"].arrayValue.compactMap(mapSong)
        let info = try await optionalCall("music.UnifiedHomepage.UnifiedHomepageSrv", "GetHomepageHeader", ["SingerMid": .init(result.mid)])["Info"]
        result.avatarUrl = Self.normalizeImageUrl(firstString(info["BaseInfo"]["Avatar"], .init(Self.artistCover(result.mid))))
        result.isFollowed = info["IsFollowed"].boolValue
        if result.fans == 0 { result.fans = info["FansNum"]["Num"].int64Value }
        return result
    }
    public func getArtistAlbums(singerMid: String, count: Int = 12) async throws -> [AlbumItem] {
        guard !singerMid.isEmpty else { return [] }
        let data = try await call("music.musichallAlbum.AlbumListServer", "GetAlbumList", ["singerMid": .init(singerMid), "order": 0,
            "begin": 0, "num": .init(max(1, min(100, count))), "songNumTag": 1, "singerID": 0], envelope: .web)
        return data["albumList"].arrayValue.compactMap { value in
            guard var a = Self.mapAlbum(value) else { return nil }
            a.id = value["albumID"].int64Value; a.size = value["totalNum"].intValue
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
            if let date = formatter.date(from: value["publishDate"].stringValue) { a.publishTimeMs = Int64(date.timeIntervalSince1970 * 1000) }
            return a
        }
    }
    public func getCollectedAlbums(limit: Int = 50) async throws -> [AlbumItem] {
        guard hasCookie else { return [] }
        return try await call("music.musicasset.AlbumFavRead", "GetAlbumFavInfo", ["uin": .init(encUin), "offset": 0, "size": .init(limit)], envelope: .android)["v_list"].arrayValue.compactMap(Self.mapAlbum)
    }
    private nonisolated static func mapAlbum(_ value: JSONValue) -> AlbumItem? {
        let mid = firstString(value["albumMid"], value["mid"]); let name = firstString(value["albumName"], value["name"])
        guard !mid.isEmpty, !name.isEmpty else { return nil }
        var a = AlbumItem(); a.id = negativeID(stableHash(mid)); a.source = .qq; a.externalId = mid; a.name = name
        a.artistName = firstString(value["singerName"], value["singer"]); a.coverUrl = albumCover(mid); a.size = value["songNum"].intValue
        return a
    }
    public func getAlbumSongs(albumMid: String) async throws -> [TrackItem] {
        guard !albumMid.isEmpty else { return [] }
        let data = try await call("music.musichallAlbum.AlbumSongList", "GetAlbumSongList", ["albumMid": .init(albumMid), "begin": 0, "num": 100, "order": 2], envelope: .web)
        return data["songList"].arrayValue.compactMap { mapSong($0["songInfo"].isNull ? $0 : $0["songInfo"]) }
    }
    public func setArtistFollowed(singerMid: String, follow: Bool) async throws -> Bool {
        guard hasCookie else { throw MusicAPIError.notLoggedIn }
        guard !singerMid.isEmpty else { return false }
        _ = try await call("Concern.ConcernSystemServer", "cgi_concern_user_v2", ["opertype": .init(follow ? 0 : 1), "source": 0,
            "userinfo": ["usertype": 1, "userid": .init(singerMid)], "encrypt_singerid": 1])
        return true
    }
    public func getListeningStat() async throws -> QqListenStat? {
        guard hasCookie else { return nil }
        let data = try await call("music.soundPower.SoundPowerSvr", "QueryLevelDetailPage")
        return QqListenStat(todaySeconds: data["todayLT"].intValue, level: data["powerInfo"]["level"].intValue,
            levelName: data["powerInfo"]["name"].stringValue, value: data["powerInfo"]["value"].int64Value, nextValue: data["powerInfo"]["nextValue"].int64Value)
    }
    public func getFriendRank(limit: Int = 10) async throws -> [QqFriendRank] {
        guard hasCookie else { return [] }
        let data = try await call("music.activeCenter.FriendRankSvr", "GetRank", ["rank_type": 1, "offset": 0, "limit": .init(max(1, min(50, limit))), "last_uin": "", "rankno": 0])
        return data["ranks"].arrayValue.map { QqFriendRank(rank: $0["no"].intValue, nickname: $0["nick"].stringValue, avatarUrl: Self.normalizeImageUrl($0["pic"].stringValue), seconds: $0["play_time"].intValue) }
    }
    public func getListenRank(take: Int = 20) async throws -> [(track: TrackItem, listenCount: Int)] {
        guard hasCookie else { return [] }
        let data = try await call("music.musicasset.PlayRecentlyRead", "GetPlayRecentlyInfo", ["requestCnt": 200, "type": 2, "updateTime": 0, "lastTime": 0])["data"]
        let rows: [(track: TrackItem, listenCount: Int)] = data["songList"].arrayValue.compactMap {
            guard let track = mapSong($0["track"]) else { return nil }; return (track, $0["listenCnt"].intValue)
        }
        return Array(rows.sorted { $0.listenCount > $1.listenCount }.prefix(max(1, take)))
    }
}
