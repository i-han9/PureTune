import Foundation

/// 保留整数精度的动态响应模型，避免十九位微信账号被浮点数截断。
public enum JSONValue: Codable, Hashable, Sendable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
                       ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    case null, string(String), integer(Int64), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue])
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .integer(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements, uniquingKeysWith: { _, new in new })) }
    public init(_ value: String) { self = .string(value) }
    public init(_ value: Int) { self = .integer(Int64(value)) }
    public init(_ value: Int64) { self = .integer(value) }
    public init(_ value: Bool) { self = .bool(value) }
    public subscript(_ key: String) -> JSONValue {
        get { if case .object(let object) = self { return object[key] ?? .null }; return .null }
        set { var values = objectValue; values[key] = newValue; self = .object(values) }
    }
    public subscript(_ index: Int) -> JSONValue { let a = arrayValue; return a.indices.contains(index) ? a[index] : .null }
    public var objectValue: [String: JSONValue] { if case .object(let value) = self { return value }; return [:] }
    public var arrayValue: [JSONValue] { if case .array(let value) = self { return value }; return [] }
    public var stringValue: String {
        switch self { case .string(let s): return s; case .integer(let i): return String(i); default: return "" }
    }
    public var int64Value: Int64 {
        switch self {
        case .integer(let i): return i
        case .number(let d): return d.isFinite && d >= Double(Int64.min) && d < Double(Int64.max) ? Int64(d) : 0
        case .string(let s): return Int64(s) ?? 0
        default: return 0
        }
    }
    public var intValue: Int { Int(clamping: int64Value) }
    public var boolValue: Bool { if case .bool(let value) = self { return value }; return int64Value != 0 }
    public var isNull: Bool { self == .null }
    public func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
    public func jsonString() throws -> String { String(decoding: try encoded(), as: UTF8.self) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int64.self) { self = .integer(i) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .string(let v): try c.encode(v)
        case .integer(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

public struct HTTPResponse: Sendable {
    public var data: Data
    public var statusCode: Int
    public var headers: [String: String]
    public var url: URL
    public init(data: Data, statusCode: Int = 200, headers: [String: String] = [:], url: URL) {
        self.data = data; self.statusCode = statusCode; self.headers = headers; self.url = url
    }
    public func header(_ name: String) -> String? { headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value }
}

public enum MusicAPIError: Error, Equatable, Sendable {
    case invalidURL, httpStatus(Int), platformCode(Int), notLoggedIn, invalidResponse, redirectLimit, noPlayableURL
}

/// 单次传输不自动重定向，Cookie 与跳转由上层逐跳处理；测试可注入录制的响应。
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
    func download(_ request: URLRequest, to destination: URL) async throws -> HTTPResponse
}
extension HTTPTransport {
    public func download(_ request: URLRequest, to destination: URL) async throws -> HTTPResponse {
        let response = try await send(request)
        if (200..<300).contains(response.statusCode) { try DiskStore.write(response.data, to: destination) }
        return response
    }
}

public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let session: URLSession
    private let redirectDelegate: RedirectDelegate
    public override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false; configuration.httpCookieStorage = nil
        configuration.urlCache = nil; configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        redirectDelegate = RedirectDelegate()
        session = URLSession(configuration: configuration, delegate: redirectDelegate, delegateQueue: nil)
        super.init()
    }
    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        return try wrap(response, data: data)
    }
    public func download(_ request: URLRequest, to destination: URL) async throws -> HTTPResponse {
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        let result = try wrap(response, data: Data())
        if (200..<300).contains(result.statusCode) {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        return result
    }
    private func wrap(_ response: URLResponse, data: Data) throws -> HTTPResponse {
        guard let http = response as? HTTPURLResponse, let url = http.url else { throw MusicAPIError.invalidResponse }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers[String(describing: key)] = String(describing: value) }
        return HTTPResponse(data: data, statusCode: http.statusCode, headers: headers, url: url)
    }
    deinit { session.invalidateAndCancel() }
    private final class RedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

actor APIHTTPClient {
    private let transport: any HTTPTransport
    private let jar: HTTPCookieStorage
    private let referer: String
    private var cookieGeneration = 0
    init(transport: any HTTPTransport, referer: String, cookies: [String: String], domain: String) {
        self.transport = transport; self.referer = referer
        // 临时配置创建独立内存 Cookie 容器，不共享 Safari 或其他客户端会话。
        jar = URLSessionConfiguration.ephemeral.httpCookieStorage!
        for (name, value) in cookies {
            if let cookie = HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"]) { jar.setCookie(cookie) }
        }
    }
    func setCookie(_ name: String, value: String, domain: String) {
        if let cookie = HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"]) { jar.setCookie(cookie) }
    }
    func cookies(for url: String) -> [String: String] {
        guard let url = URL(string: url) else { return [:] }
        return Dictionary((jar.cookies(for: url) ?? []).map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
    }
    func clearCookies() { cookieGeneration += 1; for cookie in jar.cookies ?? [] { jar.deleteCookie(cookie) } }
    func request(_ url: String, method: String = "GET", body: Data? = nil, contentType: String? = nil,
                 referer override: String? = nil, followRedirects: Bool = true, destination: URL? = nil) async throws -> HTTPResponse {
        guard let parsed = URL(string: url), ["https", "http"].contains(parsed.scheme?.lowercased() ?? "") else { throw MusicAPIError.invalidURL }
        var request = URLRequest(url: parsed)
        let startedGeneration = cookieGeneration
        request.httpMethod = method; request.httpBody = body
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue(override ?? referer, forHTTPHeaderField: "Referer")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        for _ in 0..<10 {
            try Task.checkCancellation()
            guard let currentURL = request.url else { throw MusicAPIError.invalidURL }
            request.setValue(nil, forHTTPHeaderField: "Cookie")
            if let cookies = jar.cookies(for: currentURL), !cookies.isEmpty {
                request.setValue(HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], forHTTPHeaderField: "Cookie")
            }
            let response: HTTPResponse
            if let destination { response = try await transport.download(request, to: destination) }
            else { response = try await transport.send(request) }
            // 登出后丢弃在途响应，防止旧票据重新进入 Cookie 容器。
            guard cookieGeneration == startedGeneration, !Task.isCancelled else {
                if let destination { try? FileManager.default.removeItem(at: destination) }
                throw CancellationError()
            }
            let incoming = HTTPCookie.cookies(withResponseHeaderFields: response.headers, for: currentURL)
            jar.setCookies(incoming, for: currentURL, mainDocumentURL: currentURL)
            if followRedirects, [301, 302, 303, 307, 308].contains(response.statusCode), let location = response.header("Location") {
                guard let next = URL(string: location, relativeTo: currentURL)?.absoluteURL,
                      ["http", "https"].contains(next.scheme?.lowercased() ?? "") else { throw MusicAPIError.invalidURL }
                if response.statusCode == 303 || ([301, 302].contains(response.statusCode) && request.httpMethod == "POST") {
                    request.httpMethod = "GET"; request.httpBody = nil; request.setValue(nil, forHTTPHeaderField: "Content-Type")
                }
                request.url = next
                continue
            }
            guard (followRedirects ? (200..<300) : (200..<400)).contains(response.statusCode) else { throw MusicAPIError.httpStatus(response.statusCode) }
            return response
        }
        throw MusicAPIError.redirectLimit
    }
    func json(_ url: String, body: JSONValue? = nil) async throws -> JSONValue {
        let response = try await request(url, method: body == nil ? "GET" : "POST", body: try body?.encoded(), contentType: body == nil ? nil : "application/json")
        return try JSONDecoder().decode(JSONValue.self, from: response.data)
    }
}

func formData(_ values: [String: String]) -> Data {
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    return Data(values.keys.sorted().map { key in
        (key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" + (values[key]!.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }.joined(separator: "&").utf8)
}
func queryEscape(_ value: String) -> String { String(decoding: formData(["v": value]), as: UTF8.self).dropFirst(2).description }
func firstString(_ values: JSONValue...) -> String { values.map(\.stringValue).first { !$0.isEmpty } ?? "" }
func checkCancellation(_ error: Error) throws {
    if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
}

func downloadStream(http: APIHTTPClient, paths: AppPaths, urls: [String], songId: Int64) async throws -> URL {
    try paths.createDirectories(); try paths.cleanupTemporaryAudio()
    var lastError: Error = MusicAPIError.noPlayableURL
    for url in urls {
        let ext = URL(string: url)?.pathExtension.lowercased() ?? "mp3"
        let target = paths.makeStreamURL(songId: songId, extension: ext)
        do {
            let response = try await http.request(url, destination: target)
            try Task.checkCancellation()
            guard (200..<300).contains(response.statusCode),
                  let size = (try FileManager.default.attributesOfItem(atPath: target.path)[.size]) as? NSNumber,
                  size.intValue > 1024 else { throw MusicAPIError.invalidResponse }
            return target
        } catch {
            try? FileManager.default.removeItem(at: target)
            try checkCancellation(error); lastError = error
        }
    }
    throw lastError
}
