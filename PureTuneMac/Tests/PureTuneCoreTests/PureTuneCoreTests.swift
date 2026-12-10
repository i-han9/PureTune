import XCTest
import Foundation
import AppKit
import CoreImage
import AVFoundation
import MediaPlayer
import CommonCrypto
@testable import PureTuneCore

private actor ScriptedTransport: HTTPTransport {
    typealias Handler = @Sendable (URLRequest, Int) throws -> HTTPResponse
    private let handler: Handler
    private var requests: [URLRequest] = []
    init(_ handler: @escaping Handler) { self.handler = handler }
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        requests.append(request)
        return try handler(request, requests.count - 1)
    }
    func recorded() -> [URLRequest] { requests }
}

private func reply(_ request: URLRequest, _ json: JSONValue, status: Int = 200, headers: [String: String] = [:]) throws -> HTTPResponse {
    HTTPResponse(data: try json.encoded(), statusCode: status, headers: headers, url: request.url!)
}
private func requestJSON(_ request: URLRequest) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(request.httpBody))
}
private func scratch() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("PureTuneCoreTests-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}
private func qqSong(_ id: Int64, mid: String? = nil) -> JSONValue {
    ["id": .init(id), "mid": .init(mid ?? "song\(id)"), "name": .init("歌曲\(id)"), "interval": 180,
     "singer": [["name": "歌手", "mid": "artist1"]], "album": ["mid": "album1", "name": "专辑"],
     "file": ["media_mid": "realmedia", "size_flac": 4000, "size_320mp3": 3000, "size_128mp3": 2000], "pay": ["pay_play": 1]]
}
private func qqResponse(_ data: JSONValue, code: Int = 0) -> JSONValue { ["req_1": ["code": .init(code), "data": data]] }

private actor SuspendedTransport: HTTPTransport {
    private var pending: CheckedContinuation<HTTPResponse, Error>?
    private var started = false
    private var startedWaiters: [CheckedContinuation<Void, Never>] = []
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        try await withCheckedThrowingContinuation { continuation in
            pending = continuation; started = true
            for waiter in startedWaiters { waiter.resume() }; startedWaiters.removeAll()
        }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startedWaiters.append($0) }
    }
    func finish(_ response: HTTPResponse) { pending?.resume(returning: response); pending = nil }
}

private func writeSilentWAV(to url: URL, seconds: Double) throws {
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
    let count = AVAudioFrameCount(seconds * 44100)
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
    buffer.frameLength = count
    for channel in 0..<2 { buffer.floatChannelData![channel].update(repeating: 0, count: Int(count)) }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
}

final class PureTuneCoreTests: XCTestCase, @unchecked Sendable {
    func testEAPIIndependentOpenSSLVector() throws {
        // 此向量由系统 OpenSSL AES-128-ECB 与 Python hashlib 独立计算。
        let payload = #"{"ids":"[347230]","level":"standard","encodeType":"mp3"}"#
        let expected = "FA90B329E9614F79E79598F37DC2EDB487F00D1BC4C9B24CD57E6C318B9073569338432CD7D98D1A3626E997A2C53121C461EE0E88D3D1BF3F42E78643807A29B83D00D24CECA2C01F229A64E4D80CBBDF5733349487145214CE210535112FD1BE0D767371A33090741A624AA969FC402DB4C768D05869E3AEE85C2E559EFCFACAB2B4E78BEA248BE1F37BF314FE3F8D33C4745F701671A8FC6B560E6BD46C20"
        let a = try NeteaseCrypto.encryptEApi(apiPath: "/api/song/enhance/player/url/v1", jsonPayload: payload)
        XCTAssertEqual(a["params"], expected)
        XCTAssertEqual(a, try NeteaseCrypto.encryptEApi(apiPath: "/api/song/enhance/player/url/v1", jsonPayload: payload))
        XCTAssertNotEqual(a, try NeteaseCrypto.encryptEApi(apiPath: "/api/other", jsonPayload: payload))
    }
    func testWEAPIIndependentAESAndRSAVector() throws {
        let result = try NeteaseCrypto.encryptWeApi(jsonPayload: #"{"test":1}"#, secretKey: "abcdefghijklmnop")
        XCTAssertEqual(result["params"], "+SSOxs2s3C5CNTeoDhNSywcpLY4HMUdlBylOE/3bCUQ=")
        XCTAssertEqual(result["encSecKey"], "d15a1683c992095d0c234c19966605c5c5964911268bbeda8cb8d08d834913e59d53b32358903a121b5fca784c1f5ae44951fd02524df58ecc98e52cc7cf8689b42c2e93ddf05b0592512d87f5960467e2f086c018849d76014d323500e30f13ef4cafbb0cf5a66731a3f1776c75ca35d0062dac70a3e33245afabcf47938487")
        XCTAssertThrowsError(try NeteaseCrypto.encryptWeApi(jsonPayload: "{}", secretKey: "短密钥"))
    }
    func testWEAPIRandomnessAndShape() throws {
        let a = try NeteaseCrypto.encryptWeApi(jsonPayload: "{}")
        let b = try NeteaseCrypto.encryptWeApi(jsonPayload: "{}")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a["encSecKey"]?.count, 256)
        XCTAssertTrue(try XCTUnwrap(a["encSecKey"]).allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertNotNil(Data(base64Encoded: try XCTUnwrap(a["params"])))
    }
    func testBigUIntArithmeticAndModPow() throws {
        XCTAssertEqual(BigUInt(4).modPow(BigUInt(13), modulus: BigUInt(497)), BigUInt(445))
        XCTAssertEqual(BigUInt(42).modPow(BigUInt(0), modulus: BigUInt(19)), BigUInt(1))
        XCTAssertEqual(BigUInt(42).modPow(BigUInt(0), modulus: BigUInt(1)), BigUInt(0))
        XCTAssertEqual(try XCTUnwrap(BigUInt(hex: "ffffffffffffffff")) + BigUInt(1), try XCTUnwrap(BigUInt(hex: "10000000000000000")))
        XCTAssertEqual(try XCTUnwrap(BigUInt(hex: "10000000000000000")) - BigUInt(1), try XCTUnwrap(BigUInt(hex: "ffffffffffffffff")))
        XCTAssertEqual(BigUInt(bigEndian: [0x80, 0, 1]).hex, "800001")
        XCTAssertEqual(BigUInt(hex: "000000")?.hex, "0")
        XCTAssertNil(BigUInt(hex: "xyz"))
        for base in UInt64(0)..<13 {
            for exponent in UInt64(0)..<11 {
                var reference: UInt64 = 1
                for _ in 0..<exponent { reference = reference * base % 97 }
                XCTAssertEqual(BigUInt(base).modPow(BigUInt(exponent), modulus: BigUInt(97)), BigUInt(reference))
            }
        }
    }
    func testLRCMultipleStampsFractionsAndSorting() {
        let lines = LrcParser.parse("[ar:测试]\n[00:25.5][00:10.00]text\r\n[00:01.123]毫秒\n[00:02:12]冒号\n[00:03]整秒\n[00:04.1]十分秒")
        XCTAssertEqual(lines.map(\.time), [1.123, 2.12, 3, 4.1, 10, 25.5])
        XCTAssertEqual(lines.suffix(2).map(\.text), ["text", "text"])
    }
    func testLRCNearestInclusiveWindowAndTie() {
        let lines = LrcParser.parse("[00:10]a\n[00:11]b\n[00:12]c\n[00:13]d", "[00:09.6]左界\n[00:10.4]右界\n[00:10.9]最近\n[00:12.4]包含\n[00:13.401]超出")
        XCTAssertEqual(lines.map(\.translation), ["左界", "最近", "包含", ""])
    }
    func testLRCQQPlaceholdersAndDuplicateTimestamps() {
        let lines = LrcParser.parse("[00:01]a\n[00:02]b\n[00:03]c\n[00:03]重复", "[00:01] // \n[00:02]/\n[00:03]首条\n[00:03]第二条")
        XCTAssertEqual(lines.map(\.translation), ["", "", "首条", "首条"])
        XCTAssertTrue(LrcParser.parse(nil).isEmpty)
        XCTAssertEqual(LrcParser.parse("[00:01]//").first?.text, "//")
    }
    func testLRCDenseWindowMatchesBruteForce() {
        let main = (0..<500).map { String(format: "[00:%02d.%03d]m%d", $0 / 100, ($0 % 100) * 10, $0) }.joined(separator: "\n")
        let translation = (0..<450).map { String(format: "[00:%02d.%03d]t%d", $0 / 100, ($0 % 100) * 10 + 3, $0) }.joined(separator: "\n")
        let parsed = LrcParser.parse(main, translation)
        for (i, line) in parsed.enumerated() {
            let best = (0..<450).min { abs($0 * 10 + 3 - i * 10) < abs($1 * 10 + 3 - i * 10) }!
            XCTAssertEqual(line.translation, abs(best * 10 + 3 - i * 10) <= 400 ? "t\(best)" : "")
        }
    }
    func testHash33MatchesUTF16OverflowVectors() {
        XCTAssertEqual(QQMusicApiClient.hash33("abc"), "108966")
        XCTAssertEqual(QQMusicApiClient.hash33("abc", seed: 5381), "193485963")
        XCTAssertEqual(QQMusicApiClient.hash33("qrsig-test"), "1341976211")
        XCTAssertEqual(QQMusicApiClient.hash33("qrsig-test", seed: 5381), "95079896")
        XCTAssertEqual(QQMusicApiClient.hash33("音乐🎵"), "1421629652")
        XCTAssertEqual(QQMusicApiClient.hash33("音乐🎵", seed: 5381), "1360619609")
        XCTAssertEqual(QQMusicApiClient.hash33(""), "0")
    }
    func testQQQualityInferenceAndCandidateFiltering() {
        let prefixes: [(String, AudioQuality)] = [("AI00", .master), ("Q000", .spatial), ("Q001", .spatial), ("RS01", .hiRes), ("F000", .lossless), ("M800", .exHigh), ("O600", .exHigh), ("M500", .standard), ("C400", .standard)]
        for (prefix, quality) in prefixes { XCTAssertEqual(QQMusicApiClient.inferQualityFromUrl("https://x/\(prefix.lowercased())id?key=x"), quality) }
        XCTAssertEqual(QQMusicApiClient.inferQualityFromUrl("https://x/a.flac"), .lossless)
        let meta = QQMusicApiClient.SongFileMeta(mediaMid: "real", sizeMaster: 1, sizeAtmos: 1, sizeHires: 1, sizeFlac: 1, size320: 1, size192Ogg: 1, size128: 1)
        let full = QQMusicApiClient.qualityCandidates(quality: .master, mediaMid: "real", meta: meta, isVip: true, isSuperVip: true)
        XCTAssertEqual(full, ["AI00real.flac", "RS01real.flac", "F000real.flac", "M800real.mp3", "O600real.ogg", "M500real.mp3", "C400real.m4a", nil])
        let limited = QQMusicApiClient.qualityCandidates(quality: .master, mediaMid: "real", meta: meta, isVip: false, isSuperVip: false)
        XCTAssertEqual(limited.first!, "F000real.flac")
        let absent = QQMusicApiClient.qualityCandidates(quality: .master, mediaMid: "real", meta: .init(mediaMid: "real"), isVip: true, isSuperVip: true)
        XCTAssertEqual(absent, ["C400real.m4a", nil])
    }
    func testHTMLAndBase64Lyrics() {
        let raw = "[00:01]A &amp; B &lt;x&gt; &#39; &#x1F3B5; &quot; &amp;lt;"
        let decoded = QQMusicApiClient.decodeBase64Lrc(Data(raw.utf8).base64EncodedString())
        XCTAssertEqual(decoded, "[00:01]A & B <x> ' 🎵 \" &lt;")
        XCTAssertEqual(QQMusicApiClient.decodeBase64Lrc("%%%"), "")
        XCTAssertEqual(QQMusicApiClient.decodeHTMLEntities("&#xD800; &unknown;"), "&#xD800; &unknown;")
    }
    func testAudioQualityNamesAndLevels() {
        let names = ["标准", "较高", "极高", "无损", "Hi-Res", "高清臻音", "超清母带"]
        let qq = ["标准品质", "HQ 高品质", "HQ 高品质", "SQ 无损", "Hi-Res 品质", "臻品全景声", "臻品母带 2.0"]
        for (i, quality) in AudioQuality.allCases.enumerated() {
            XCTAssertEqual(AudioQuality.fromApiLevel(quality.apiLevel.uppercased()), quality)
            XCTAssertEqual(quality.displayName(for: .netease), names[i])
            XCTAssertEqual(quality.displayName(for: .qq), qq[i])
            XCTAssertEqual(quality.badgeText(for: .qq), qq[i])
        }
        XCTAssertEqual(AudioQuality.lossless.badgeText(), "无损音质")
        XCTAssertEqual(AudioQuality.fromApiLevel("dolby"), .spatial)
        XCTAssertEqual(AudioQuality.fromApiLevel("sky"), .spatial)
        XCTAssertNil(AudioQuality.fromApiLevel("invalid"))
    }
    func testTrackFormattingFallbackAndCodable() throws {
        var track = TrackItem(id: 1, artists: "甲 / 乙/ 丙", coverUrl: "https://p1.music.126.net/a?x=1", durationMs: 3_661_999, fee: 1)
        track.primaryArtistId = 10
        XCTAssertEqual(track.durationText, "1:01:01")
        XCTAssertEqual(track.vipBadge, "VIP")
        XCTAssertEqual(track.thumbCoverUrl, "https://p1.music.126.net/a?x=1&param=80y80")
        XCTAssertEqual(track.artistList.map(\.name), ["甲", "乙", "丙"])
        XCTAssertEqual(track.artistList.map(\.hasTrailingSeparator), [true, true, false])
        XCTAssertEqual(track.artistList.first?.id, 10)
        track.durationMs = 61_000; XCTAssertEqual(track.durationText, "01:01")
        track.source = .qq; track.coverUrl = "https://y.gtimg.cn/T002R300x300M000x.jpg"
        XCTAssertTrue(track.thumbCoverUrl.contains("R150x150"))
        let roundtrip = try JSONDecoder().decode(TrackItem.self, from: JSONEncoder().encode(track))
        XCTAssertEqual(track, roundtrip)
        let legacy = try JSONDecoder().decode(TrackItem.self, from: Data(#"{"id":1,"artists":"甲/乙"}"#.utf8))
        XCTAssertEqual(legacy.artistList.count, 2)
        track.artistList = [ArtistRef(id: 99, name: "指定")]
        XCTAssertEqual(track.artistList.first?.name, "指定")
    }
    func testPlaylistFormattingAndAlbumDate() {
        for (count, text) in [(Int64(0), ""), (9999, "9999"), (10001, "1万"), (100_000_000, "1亿"), (150_000_000, "1.5亿")] {
            XCTAssertEqual(PlaylistItem(playCount: count).playCountText, text)
        }
        XCTAssertEqual(PlaylistItem(coverUrl: "https://x?PARAM=20y20").thumbCoverUrl, "https://x?PARAM=20y20")
        var album = AlbumItem(); XCTAssertEqual(album.dateText, "")
        album.publishTimeMs = 1_704_110_400_000
        XCTAssertEqual(album.yearText, "2024年"); XCTAssertTrue(album.dateText.hasPrefix("2024年1月"))
    }
    func testSettingsPersistenceAndMissingFieldDefaults() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let service = AppSettingsService(rootDirectory: root)
        XCTAssertEqual(service.load().themePreset, "RosePaper")
        XCTAssertEqual(service.load().pauseFadeMs, 650)
        XCTAssertTrue(service.load().showMenuBarControl)
        var settings = AppSettings(); settings.qqQuality = .master; settings.desktopLyricsLeft = 123.5
        settings.desktopLyricsOnMinimize = true; settings.showMenuBarControl = false; settings.desktopLyricsTop = -50
        try service.save(settings)
        XCTAssertEqual(AppSettingsService(rootDirectory: root).load(), settings)
        try Data(#"{"themePreset":"Carbon"}"#.utf8).write(to: service.paths.settings)
        XCTAssertEqual(service.load().themePreset, "Carbon")
        XCTAssertEqual(service.load().pauseFadeMs, 650)
        XCTAssertTrue(service.load().showMenuBarControl)
        try Data("broken".utf8).write(to: service.paths.settings)
        XCTAssertEqual(service.load(), AppSettings())
    }
    func testStartupAndPlaylistCacheIsolation() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let cache = LocalCacheService(rootDirectory: root)
        XCTAssertNil(cache.load())
        var data = StartupCacheData(); data.user = UserProfile(userId: 42, nickname: "测试")
        data.lastQueue = [TrackItem(id: 42, name: "歌曲")]; data.likedSongIds = [42]; data.lastQueueSourceName = "测试歌单"
        try cache.save(data); XCTAssertEqual(LocalCacheService(rootDirectory: root).load(), data)
        try cache.savePlaylistTracks(cacheKey: "../../escape", tracks: data.lastQueue)
        XCTAssertEqual(cache.loadPlaylistTracks(cacheKey: "../../escape"), data.lastQueue)
        XCTAssertNil(cache.loadPlaylistTracks(cacheKey: "qq:42"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.json").path))
        XCTAssertTrue(cache.paths.settings.path.hasPrefix(root.path))
        XCTAssertTrue(cache.paths.caches.path.hasPrefix(root.path))
    }
    func testStreamCleanupProtectsActiveAndPreheatedFiles() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root); try paths.createDirectories()
        let active = paths.makeStreamURL(songId: 1, extension: "mp3"), old = paths.makeStreamURL(songId: 2, extension: "flac")
        let fresh = paths.makeStreamURL(songId: 3, extension: "m4a"), protected = paths.makeStreamURL(songId: 4, extension: "mp3")
        let unrelated = paths.caches.appendingPathComponent("unrelated.mp3")
        for url in [active, old, fresh, protected, unrelated] { try Data([1]).write(to: url) }
        let now = Date()
        for url in [active, old, protected, unrelated] { try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-4000)], ofItemAtPath: url.path) }
        StreamFileRegistry.shared.retain(active); StreamFileRegistry.shared.retain(active)
        defer { StreamFileRegistry.shared.release(active) }
        StreamFileRegistry.shared.release(active)
        XCTAssertEqual(try paths.cleanupTemporaryAudio(now: now, protecting: [protected]), 1)
        for url in [active, fresh, protected, unrelated] { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }
    func testStreamCleanupProtectsFileOpenedThroughSymlink() throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root); try paths.createDirectories()
        let target = paths.makeStreamURL(songId: 9, extension: "mp3")
        let link = root.appendingPathComponent("playing.mp3")
        try Data([1]).write(to: target)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-4000)], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        StreamFileRegistry.shared.retain(link); defer { StreamFileRegistry.shared.release(link) }
        XCTAssertEqual(try paths.cleanupTemporaryAudio(), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }
    func testJSONPreservesNineteenDigitAccount() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"musicid":1234567890123456789}"#.utf8))
        XCTAssertEqual(json["musicid"].stringValue, "1234567890123456789")
        XCTAssertEqual(json["musicid"].int64Value, 1_234_567_890_123_456_789)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: json.encoded()), json)
    }
    @MainActor
    func testColorExtractionAndQRRoundtrip() throws {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 48 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(NSColor.red.cgColor); bitmap.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        let cg = try XCTUnwrap(bitmap.makeImage())
        let palette = ColorExtractor.extract(cgImage: cg)
        XCTAssertEqual(palette.primary, RGBAColor(r: 186, g: 15, b: 15))
        XCTAssertEqual(palette.deepBase, RGBAColor(r: 36, g: 11, b: 15))
        XCTAssertNotEqual(palette.primary, palette.secondary)
        XCTAssertEqual(ColorExtractor.extract(NSImage(cgImage: cg, size: NSSize(width: 48, height: 48))), palette)
        XCTAssertEqual(ColorExtractor.extract(cgImage: nil), AmbientPalette())
        let url = "https://music.163.com/login?codekey=test123"
        let qr = try XCTUnwrap(QrCodeGenerator.generate(url: url))
        let image = try XCTUnwrap(qr.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertGreaterThan(image.width, 400)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(), options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let features = detector.features(in: CIImage(cgImage: image)).compactMap { $0 as? CIQRCodeFeature }
        XCTAssertEqual(features.first?.messageString, url)
    }
    func testQQVipParsingRejectsGreyAndAudiobook() {
        let excluded: JSONValue = ["NewIconInfo": ["iconlist": [["srcUrl": "https://x/svip_g.png", "Helptxt": "超级会员"], ["srcUrl": "https://x/bookvip/a", "Helptxt": "绿钻"]]]]
        XCTAssertFalse(QQMusicApiClient.parseVip(excluded).isVip)
        let actual: JSONValue = ["NewIconInfo": ["iconlist": [["srcUrl": "https://x/greenvip/a", "Helptxt": "豪华绿钻"], ["srcUrl": "https://x/svip/a", "Helptxt": "年费超级会员"]]]]
        XCTAssertEqual(QQMusicApiClient.parseVip(actual).label, "年费超级会员")
    }
    func testCookieIsolationPersistenceAndLogout() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let transport = ScriptedTransport { request, _ in try reply(request, [:]) }
        let qq = QQMusicApiClient(paths: paths, transport: transport)
        let accepted = try await qq.saveCookieString("uin=o001234567; qm_keyst=test; wxuin=1234567890123456789")
        XCTAssertTrue(accepted)
        let account = await qq.uin; XCTAssertEqual(account, "1234567890123456789")
        let type = await qq.loginType; XCTAssertEqual(type, 1)
        let restored = QQMusicApiClient(paths: paths, transport: transport)
        let restoredCookie = await restored.hasCookie; XCTAssertTrue(restoredCookie)
        let netease = NeteaseApiClient(paths: paths, transport: transport)
        let n = await netease.sessionCookies(); XCTAssertNil(n["qm_keyst"]); XCTAssertEqual(n["os"], "pc")
        try await netease.saveSession()
        let isolatedPaths = AppPaths(rootDirectory: root.appendingPathComponent("other"))
        let isolated = NeteaseApiClient(paths: isolatedPaths, transport: transport)
        XCTAssertNil(n["MUSIC_U"])
        let isolatedCookies = await isolated.sessionCookies(); XCTAssertNil(isolatedCookies["qm_keyst"])
        try await qq.clearCookie(); XCTAssertFalse(FileManager.default.fileExists(atPath: paths.qqCookie.path))
        let cleared = await qq.hasCookie; XCTAssertFalse(cleared)
        try await netease.logout(); XCTAssertFalse(FileManager.default.fileExists(atPath: paths.neteaseSession.path))
    }

    func testQQLoginRedirectAndOAuthCodeExchange() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, index in
            let url = request.url!
            switch index {
            case 0:
                XCTAssertEqual(url.path, "/ptqrshow")
                return HTTPResponse(data: Data([137, 80, 78, 71]), headers: ["Set-Cookie": "qrsig=testsig; Domain=.qq.com; Path=/"], url: url)
            case 1:
                XCTAssertTrue(url.absoluteString.contains("ptqrtoken=" + QQMusicApiClient.hash33("testsig")))
                return HTTPResponse(data: Data("ptuiCB('0','0','https://ssl.ptlogin2.qq.com/check_sig','0','ok','nick');".utf8), url: url)
            case 2:
                return HTTPResponse(data: Data(), statusCode: 302, headers: ["Location": "https://graph.qq.com/landing", "Set-Cookie": "p_skey=testkey; Domain=.qq.com; Path=/"], url: url)
            case 3: return HTTPResponse(data: Data(), url: url)
            case 4:
                XCTAssertEqual(url.path, "/oauth2.0/authorize")
                XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("p_skey=testkey") == true)
                return HTTPResponse(data: Data(), statusCode: 302, headers: ["Location": "https://y.qq.com/callback?code=ABC123&state=state"], url: url)
            case 5:
                let json = try requestJSON(request)
                XCTAssertEqual(json["req_1"]["module"], "QQConnectLogin.LoginServer")
                XCTAssertEqual(json["req_1"]["param"]["code"], "ABC123")
                return try reply(request, qqResponse([:]), headers: ["Set-Cookie": "qm_keyst=music-ticket; Domain=.qq.com; Path=/"])
            default: XCTFail("出现非预期请求"); return try reply(request, [:])
            }
        }
        let client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let png = try await client.createLoginQr(); XCTAssertNotNil(png)
        let state = try await client.pollQrLogin(); XCTAssertEqual(state.status, .success)
        let requests = await transport.recorded(); XCTAssertEqual(requests.count, 6)
        let restored = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let loggedIn = await restored.hasCookie; XCTAssertTrue(loggedIn)
    }
    func testWeChatLoginAndProfilePreventQQAvatar() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, i in
            switch i {
            case 0: return HTTPResponse(data: Data(#"<img src="/connect/qrcode/UUID_test">"#.utf8), url: request.url!)
            case 1: return HTTPResponse(data: Data([137, 80, 78, 71]), url: request.url!)
            case 2: return HTTPResponse(data: Data("window.wx_errcode=404;".utf8), url: request.url!)
            case 3: return HTTPResponse(data: Data("window.wx_errcode=405;window.wx_code='wxCODE';".utf8), url: request.url!)
            case 4:
                let body = try requestJSON(request)
                XCTAssertEqual(body["req_1"]["module"], "music.login.LoginServer")
                return try reply(request, qqResponse(["musicid": 1234567890123456789, "musickey": "wx-ticket", "openid": "wx-open", "nick": "微信用户"]))
            default: return try reply(request, qqResponse([:]))
            }
        }
        let client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        _ = try await client.createWeChatLoginQr()
        let scanned = try await client.pollWeChatQrLogin(); XCTAssertEqual(scanned.status, .scanned)
        let success = try await client.pollWeChatQrLogin(); XCTAssertEqual(success.status, .success)
        _ = try await client.loadProfile()
        let uin = await client.uin; XCTAssertEqual(uin, "1234567890123456789")
        let avatar = await client.avatarUrl; XCTAssertEqual(avatar, "")
        let envelope = await client.androidEnvelope(module: "test", method: "test", param: [:])
        XCTAssertEqual(envelope["comm"]["openid"], "wx-open")
        XCTAssertEqual(envelope["comm"]["tmeLoginType"], 1)
    }
    func testQQAllPlaylistPagesAndTrackMetadata() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, _ in
            let body = try requestJSON(request), param = body["req_1"]["param"]
            XCTAssertEqual(param["dirid"], 201)
            let begin = param["song_begin"].intValue
            let items = (begin..<min(205, begin + 100)).map { qqSong(Int64($0 + 1)) }
            return try reply(request, qqResponse(["total_song_num": 205, "songlist": .array(items)]))
        }
        let client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        _ = try await client.saveCookieString("uin=123456; qm_keyst=test")
        let tracks = try await client.getPlaylistSongs(externalId: "liked")
        XCTAssertEqual(tracks.count, 205); XCTAssertEqual(tracks.last?.id, -205)
        XCTAssertEqual(tracks.first?.mediaMid, "realmedia"); XCTAssertEqual(tracks.first?.fee, 1)
        XCTAssertEqual(tracks.first?.durationMs, 180_000); XCTAssertEqual(tracks.first?.externalArtistId, "artist1")
        let requests = await transport.recorded(); XCTAssertEqual(requests.count, 3)
    }
    func testQQ104003FallbackUsesRealMediaMid() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, i in
            if i == 0 { return try reply(request, qqResponse(["track_info": qqSong(1)])) }
            let body = try requestJSON(request)
            let filename = body["req_1"]["param"]["filename"][0].stringValue
            XCTAssertTrue(filename.contains("realmedia"))
            if filename.hasPrefix("F000") { return try reply(request, qqResponse(["midurlinfo": [["result": 104003, "purl": ""]]])) }
            XCTAssertEqual(filename, "M800realmedia.mp3")
            return try reply(request, qqResponse(["midurlinfo": [["result": 0, "purl": .init(filename + "?vkey=ok")]], "sip": ["http://dl.stream.qqmusic.qq.com/", "https://dl.stream.qqmusic.qq.com/"]]))
        }
        let client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        _ = try await client.saveCookieString("uin=123456; qm_keyst=test")
        let result = try await client.getSongUrl(songMid: "song1", quality: .lossless)
        XCTAssertEqual(result.actualQuality, .exHigh)
        XCTAssertEqual(result.url, "https://dl.stream.qqmusic.qq.com/M800realmedia.mp3?vkey=ok")
        XCTAssertNil(result.error)
    }
    func testQQHighQualityHEADFailureFallsBack() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, _ in
            if request.httpMethod == "HEAD" { return HTTPResponse(data: Data(), statusCode: 404, url: request.url!) }
            let body = try requestJSON(request), method = body["req_1"]["method"].stringValue
            if method == "GetHomepageHeader" {
                return try reply(request, qqResponse(["Info": ["BaseInfo": ["Name": "用户", "Avatar": "https://x/avatar"], "NewIconInfo": ["iconlist": [["srcUrl": "https://x/svip/a", "Helptxt": "超级会员"]]]]]))
            }
            if method == "get_song_detail_yqq" {
                var song = qqSong(1); song["file"]["size_new"] = [10000, 0, 0]
                return try reply(request, qqResponse(["track_info": song]))
            }
            let filename = body["req_1"]["param"]["filename"][0].stringValue
            return try reply(request, qqResponse(["midurlinfo": [["result": 0, "purl": .init(filename)]], "sip": ["https://dl.stream.qqmusic.qq.com/"]]))
        }
        let client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        _ = try await client.saveCookieString("uin=123456; qm_keyst=test"); _ = try await client.loadProfile()
        let result = try await client.getSongUrl(songMid: "song1", quality: .master)
        XCTAssertEqual(result.actualQuality, .lossless)
        let requests = await transport.recorded(); XCTAssertEqual(requests.filter { $0.httpMethod == "HEAD" }.count, 1)
    }
    func testQQDownloadRefererMirrorAndPartialCleanup() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, _ in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://y.qq.com/")
            if request.url?.host == "ws.stream.qqmusic.qq.com" { return HTTPResponse(data: Data(repeating: 1, count: 2048), url: request.url!) }
            return HTTPResponse(data: Data(), statusCode: 403, url: request.url!)
        }
        let paths = AppPaths(rootDirectory: root), client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let file = try await client.downloadAudioToTempFile(url: "https://dl.stream.qqmusic.qq.com/M500id.mp3?vkey=signed", songId: 5)
        XCTAssertEqual(try Data(contentsOf: file).count, 2048)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: paths.caches.path).filter { $0.hasPrefix("stream_") }.count, 1)
        let requests = await transport.recorded(); XCTAssertEqual(requests.last?.url?.query, "vkey=signed")
    }
    func testNeteaseSearchThreeStageFallback() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, i in
            if i < 2 { return try reply(request, ["result": ["songs": []]]) }
            return try reply(request, ["result": ["songs": [["id": 1, "name": "结果", "artists": [["id": 3, "name": "歌手"]], "album": ["id": 4, "name": "专辑", "picUrl": "http://x/a"], "duration": 123000]]]])
        }
        let client = NeteaseApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let tracks = try await client.searchSongs(keyword: "测试")
        XCTAssertEqual(tracks.first?.coverUrl, "https://x/a")
        XCTAssertEqual(tracks.first?.primaryArtistId, 3)
        let requests = await transport.recorded()
        XCTAssertEqual(requests.map { $0.url!.path }, ["/eapi/cloudsearch/pc", "/weapi/cloudsearch/get/web", "/weapi/search/get"])
    }
    func testNeteaseLargePlaylistParallelBatchesRestoreOrder() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, i in
            if i == 0 { return try reply(request, ["playlist": ["trackIds": .array((1...1001).map { ["id": .init($0)] })]]) }
            let ids = i == 1 ? Array(501...1000) : i == 2 ? [1001] : Array(1...500)
            return try reply(request, ["songs": .array(ids.reversed().map { ["id": .init($0), "name": .init("\($0)")] })])
        }
        let client = NeteaseApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let tracks = try await client.getPlaylistTracks(playlistId: 99)
        XCTAssertEqual(tracks.map(\.id), (1...1001).map(Int64.init))
        XCTAssertEqual(tracks.map(\.index), Array(1...1001))
        let requests = await transport.recorded(); XCTAssertEqual(requests.count, 4)
    }
    func testNeteaseURLFallbackCacheAndGuestCookie() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, i in
            if request.url!.path == "/weapi/register/anonimous" { return try reply(request, ["code": 200], headers: ["Set-Cookie": "MUSIC_A=guest; Domain=.music.163.com; Path=/"]) }
            if i < 6 { return try reply(request, ["data": [["url": .null]]]) }
            return try reply(request, ["data": [["url": "https://m.music.126.net/a.mp3", "br": 128000, "size": 10000]]])
        }
        let client = NeteaseApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let first = try await client.getSongUrl(songId: 1, quality: .master)
        XCTAssertEqual(first.level, "standard")
        let second = try await client.getSongUrl(songId: 1, quality: .master); XCTAssertEqual(first, second)
        let requests = await transport.recorded(); XCTAssertEqual(requests.count, 7)
        XCTAssertTrue(requests.dropFirst().allSatisfy { $0.value(forHTTPHeaderField: "Cookie")?.contains("MUSIC_A=guest") == true })
    }
    func testCancelledSearchDoesNotTriggerFallbacks() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { _, _ in throw CancellationError() }
        let client = NeteaseApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        do { _ = try await client.searchSongs(keyword: "取消"); XCTFail("应传播取消") } catch { XCTAssertTrue(error is CancellationError) }
        let requests = await transport.recorded(); XCTAssertEqual(requests.count, 1)
    }
    @MainActor
    func testLowPowerDebounceAndImmediateRecovery() async throws {
        let monitor = LowPowerMonitor(delay: 0.03)
        defer { monitor.stop() }
        monitor.updateVisibility(isMinimized: true, isOccluded: true, foregroundAppIsFullscreen: false, isAppActive: false)
        XCTAssertFalse(monitor.isLowPowerActive)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(monitor.isLowPowerActive)
        monitor.updateVisibility(isMinimized: false, isOccluded: false, foregroundAppIsFullscreen: false, isAppActive: true)
        XCTAssertFalse(monitor.isLowPowerActive)
        monitor.updateVisibility(isMinimized: false, isOccluded: true, foregroundAppIsFullscreen: false, isAppActive: false)
        monitor.updateVisibility(isMinimized: false, isOccluded: false, foregroundAppIsFullscreen: false, isAppActive: true)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(monitor.isLowPowerActive)
        monitor.updateVisibility(isMinimized: false, isOccluded: false, foregroundAppIsFullscreen: true, isAppActive: false)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(monitor.isLowPowerActive)
    }

    func testLateCookieResponseCannotUndoLogout() async throws {
        let transport = SuspendedTransport()
        let http = APIHTTPClient(transport: transport, referer: "https://music.163.com/", cookies: [:], domain: ".music.163.com")
        let request = Task { try await http.request("https://music.163.com/test") }
        await transport.waitUntilStarted()
        await http.clearCookies()
        await transport.finish(HTTPResponse(data: Data(), headers: ["Set-Cookie": "MUSIC_U=old-ticket; Domain=.music.163.com; Path=/"], url: URL(string: "https://music.163.com/test")!))
        do { _ = try await request.value; XCTFail("登出前的在途请求必须失效") } catch { XCTAssertTrue(error is CancellationError) }
        let cookies = await http.cookies(for: "https://music.163.com"); XCTAssertNil(cookies["MUSIC_U"])
    }
    func testRedirectDoesNotLeakCookieToDifferentDomain() async throws {
        let transport = ScriptedTransport { request, i in
            if i == 0 {
                XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("ticket=private") == true)
                return HTTPResponse(data: Data(), statusCode: 302, headers: ["Location": "https://other.example/resource"], url: request.url!)
            }
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            return HTTPResponse(data: Data(), url: request.url!)
        }
        let http = APIHTTPClient(transport: transport, referer: "", cookies: ["ticket": "private"], domain: ".qq.com")
        _ = try await http.request("https://u.y.qq.com/test")
    }
    func testCancelledResponseCannotInstallCookies() async throws {
        let transport = SuspendedTransport()
        let http = APIHTTPClient(transport: transport, referer: "", cookies: [:], domain: ".qq.com")
        let request = Task { try await http.request("https://u.y.qq.com/test") }
        await transport.waitUntilStarted()
        request.cancel()
        await transport.finish(HTTPResponse(data: Data(), headers: ["Set-Cookie": "qm_keyst=cancelled-test-ticket; Domain=.qq.com; Path=/"], url: URL(string: "https://u.y.qq.com/test")!))
        do { _ = try await request.value; XCTFail("取消后的成功响应必须被丢弃") }
        catch { XCTAssertTrue(error is CancellationError) }
        let cookies = await http.cookies(for: "https://u.y.qq.com")
        XCTAssertNil(cookies["qm_keyst"])
    }
    func testCancelledDownloadRemovesLateFile() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let transport = SuspendedTransport()
        let http = APIHTTPClient(transport: transport, referer: "", cookies: [:], domain: ".qq.com")
        let request = Task { try await downloadStream(http: http, paths: paths, urls: ["https://u.y.qq.com/test.mp3"], songId: 1) }
        await transport.waitUntilStarted()
        request.cancel()
        await transport.finish(HTTPResponse(data: Data(repeating: 0, count: 2048), url: URL(string: "https://u.y.qq.com/test.mp3")!))
        do { _ = try await request.value; XCTFail("取消后的下载必须失败并清理文件") }
        catch { XCTAssertTrue(error is CancellationError) }
        let files = try FileManager.default.contentsOfDirectory(at: paths.caches, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.contains { $0.lastPathComponent.hasPrefix("stream_") })
    }
    func testQQBilingualLyricCache() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, _ in
            let body = try requestJSON(request)
            XCTAssertEqual(body["comm"]["ct"], 24)
            XCTAssertEqual(body["req_1"]["method"], "GetPlayLyricInfo")
            return try reply(request, qqResponse(["lyric": .init(Data("[00:01]hello &amp; goodbye".utf8).base64EncodedString()),
                "trans": .init(Data("[00:01.3]你好与再见\n[00:02]//".utf8).base64EncodedString())]))
        }
        let client = QQMusicApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let a = try await client.getLyrics(songMid: "test", songId: 1)
        XCTAssertEqual(a.first?.text, "hello & goodbye")
        XCTAssertEqual(a.first?.translation, "你好与再见")
        let b = try await client.getLyrics(songMid: "test", songId: 1); XCTAssertEqual(a, b)
        let requests = await transport.recorded(); XCTAssertEqual(requests.count, 1)
    }
    func testNeteaseSuggestionCoverBatchAndFMFallback() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { request, _ in
            switch request.url!.path {
            case "/weapi/search/suggest/web": return try reply(request, ["result": ["songs": [["id": 1, "name": "建议"]], "artists": [["id": 7, "name": "歌手"]]]])
            case "/weapi/v3/song/detail": return try reply(request, ["songs": [["id": 1, "name": "建议", "al": ["picUrl": "http://x/cover", "name": "专辑"], "dt": 5000]]])
            case "/weapi/v1/radio/get": return try reply(request, ["data": []])
            case "/weapi/personalized/newsong": return try reply(request, ["result": [["song": ["id": 8, "name": "新歌"], "picUrl": "http://x/new"]]])
            default: XCTFail("非预期接口"); return try reply(request, [:])
            }
        }
        let client = NeteaseApiClient(paths: AppPaths(rootDirectory: root), transport: transport)
        let suggest = try await client.getSearchSuggest(keyword: "建议")
        XCTAssertEqual(suggest.songs.first?.coverUrl, "https://x/cover")
        XCTAssertEqual(suggest.songs.first?.durationMs, 5000)
        XCTAssertEqual(suggest.keywords, ["歌手", "建议"])
        let fm = try await client.getPersonalFm(); XCTAssertEqual(fm.first?.name, "新歌")
    }
    @MainActor
    func testImageCacheDedupDiskThumbnailAndMemoryTrim() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 800 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(NSColor.blue.cgColor); bitmap.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(bitmap.makeImage()))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let transport = ScriptedTransport { request, _ in HTTPResponse(data: png, url: request.url!) }
        let cache = ImageCacheService(paths: AppPaths(rootDirectory: root), transport: transport)
        let url = "https://p1.music.126.net/test?param=999y999&keep=1"
        let first = Task { @MainActor in await cache.getImage(url) != nil }
        let second = Task { @MainActor in await cache.getImage(url) != nil }
        let a = await first.value, b = await second.value
        XCTAssertTrue(a && b)
        let calls = await transport.recorded(); XCTAssertEqual(calls.count, 1)
        XCTAssertTrue(calls[0].url!.absoluteString.contains("param=320y320"))
        let large = try XCTUnwrap(cache.tryGetCached(url))
        XCTAssertLessThanOrEqual(large.size.width, 320)
        _ = await cache.getImage(url, decodeSize: 80)
        cache.trimMemory()
        XCTAssertNil(cache.tryGetCached(url)); XCTAssertNotNil(cache.tryGetCached(url, decodeSize: 80))
        _ = await cache.getImage(url)
        let allCalls = await transport.recorded(); XCTAssertEqual(allCalls.count, 2)
        let stats = await cache.getDiskCacheStats(); XCTAssertEqual(stats.fileCount, 2)
        XCTAssertGreaterThan(stats.totalBytes, 0)
        let cleared = await cache.clearDiskCache(); XCTAssertEqual(cleared, 2)
        XCTAssertNil(cache.tryGetCached(url, decodeSize: 80))
    }
    @MainActor
    func testNativeAudioLocalLoadPreheatFadeAndFileLifetime() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root); try paths.createDirectories()
        let first = paths.makeStreamURL(songId: 1, extension: "wav"), next = paths.makeStreamURL(songId: 2, extension: "wav")
        try writeSilentWAV(to: first, seconds: 2); try writeSilentWAV(to: next, seconds: 2)
        let engine = GaplessAudioEngine(paths: paths); defer { engine.stop() }
        let a = TrackItem(id: 1, name: "静音一", durationMs: 2000), b = TrackItem(id: 2, name: "静音二", durationMs: 2000)
        engine.setQueueAndSelect([a, b], selected: a); engine.isMuted = true
        try await engine.play(track: a, url: first, startPlaying: false)
        XCTAssertEqual(engine.currentTrack?.id, 1); XCTAssertGreaterThan(engine.duration, 1.9)
        try await engine.prepareNext(track: b, url: next)
        XCTAssertTrue(engine.hasPreloaded(track: b))
        XCTAssertTrue(StreamFileRegistry.shared.isRetained(first)); XCTAssertTrue(StreamFileRegistry.shared.isRetained(next))
        for file in [first, next] { try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-4000)], ofItemAtPath: file.path) }
        XCTAssertEqual(try paths.cleanupTemporaryAudio(), 0)
        await engine.seek(to: 0.5); XCTAssertEqual(engine.position, 0.5, accuracy: 0.05)
        engine.resume(fadeInMs: 0); XCTAssertTrue(engine.isPlaying)
        engine.pauseFadeMs = 40; engine.pause(); XCTAssertTrue(engine.isFadingOut)
        try await Task.sleep(for: .milliseconds(80)); XCTAssertFalse(engine.isFadingOut); XCTAssertFalse(engine.isPlaying)
        engine.clearPreload(); XCTAssertFalse(StreamFileRegistry.shared.isRetained(next))
        engine.stop(); XCTAssertFalse(StreamFileRegistry.shared.isRetained(first))
        XCTAssertEqual(try paths.cleanupTemporaryAudio(), 2)
    }
    @MainActor
    func testNativeAudioQueueAdvancesOnce() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root); try paths.createDirectories()
        let first = paths.makeStreamURL(songId: 11, extension: "wav"), next = paths.makeStreamURL(songId: 12, extension: "wav")
        try writeSilentWAV(to: first, seconds: 0.4); try writeSilentWAV(to: next, seconds: 2)
        let engine = GaplessAudioEngine(paths: paths); defer { engine.stop() }
        let a = TrackItem(id: 11, durationMs: 400), b = TrackItem(id: 12, durationMs: 2000)
        engine.setQueueAndSelect([a, b], selected: a); engine.isMuted = true
        let advanced = expectation(description: "预热曲目自动接续")
        var finished: [Int64] = []
        engine.onTrackFinished = { track, _ in finished.append(track.id) }
        engine.onGaplessTrackAdvanced = { track in XCTAssertEqual(track.id, 12); advanced.fulfill() }
        try await engine.play(track: a, url: first, startPlaying: false)
        try await engine.prepareNext(track: b, url: next)
        engine.resume(fadeInMs: 0)
        await fulfillment(of: [advanced], timeout: 5)
        XCTAssertEqual(engine.currentTrack?.id, 12)
        XCTAssertEqual(finished, [11])
        XCTAssertFalse(StreamFileRegistry.shared.isRetained(first))
        XCTAssertTrue(StreamFileRegistry.shared.isRetained(next))
    }
    @MainActor
    func testQueueUsesSourceIdentityAndStableShufflePrefetch() {
        let engine = GaplessAudioEngine(); defer { engine.stop() }
        let a = TrackItem(id: 1), b = TrackItem(id: 1, source: .qq, externalId: "qq1")
        engine.setQueueAndSelect([a], selected: a); engine.appendToQueue([b, a])
        XCTAssertEqual(engine.queue.count, 2)
        engine.mode = .singleLoop; XCTAssertEqual(engine.peekNextTrack()?.identity, a.identity)
        XCTAssertEqual(engine.getNextTrack(manual: true)?.identity, b.identity)
        engine.mode = .shuffle
        XCTAssertEqual(engine.peekNextTrack()?.identity, b.identity)
        XCTAssertEqual(engine.peekNextTrack()?.identity, b.identity)
    }
    @MainActor
    func testNowPlayingMetadataAndProgress() {
        let center = MPNowPlayingInfoCenter.default()
        let service = NowPlayingService(center: center); defer { service.invalidate() }
        let track = TrackItem(id: 7, name: "歌曲", artists: "歌手", album: "专辑", durationMs: 180000)
        service.update(track: track, position: 12, isPlaying: true)
        XCTAssertEqual(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "歌曲")
        XCTAssertEqual(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double, 180)
        service.updateProgress(position: 20, isPlaying: false)
        XCTAssertEqual(center.nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 20)
        XCTAssertEqual(center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        service.clear(); XCTAssertNil(center.nowPlayingInfo)
    }
}
