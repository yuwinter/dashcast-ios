import Foundation

/// WebDAV 服务器配置模型（兼容 Alist / OpenList / 群晖 / 飞牛 / 极空间 / 坚果云 / Nginx WebDAV）
public struct WebDAVServerConfig: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var baseURLString: String
    public var username: String
    public var password: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        baseURLString: String,
        username: String = "",
        password: String = ""
    ) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.username = username
        self.password = password
    }

    public var authorizationHeaderValue: String? {
        guard !username.isEmpty || !password.isEmpty else { return nil }
        let raw = "\(username):\(password)"
        guard let data = raw.data(using: .utf8) else { return nil }
        return "Basic \(data.base64EncodedString())"
    }

    public var normalizedBaseURL: URL? {
        guard let url = URLNormalizer.normalize(baseURLString) else { return nil }
        return WebDAVClient.ensureDirectoryTrailingSlash(url)
    }
}

/// WebDAV 目录项（文件夹或音视频文件）
public struct WebDAVEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { url.absoluteString }
    public let name: String
    public let url: URL
    public let isDirectory: Bool
    public let contentLength: Int64
    public let contentType: String

    public init(
        name: String,
        url: URL,
        isDirectory: Bool,
        contentLength: Int64 = 0,
        contentType: String = ""
    ) {
        self.name = name
        self.url = url
        self.isDirectory = isDirectory
        self.contentLength = contentLength
        self.contentType = contentType
    }

    public var isPlayableMedia: Bool {
        if isDirectory { return false }
        let ext = url.pathExtension.lowercased()
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "ts", "m3u8", "webm", "avi", "flv", "mp3", "m4a", "flac"]
        if videoExts.contains(ext) { return true }
        return contentType.lowercased().hasPrefix("video/") || contentType.lowercased().hasPrefix("audio/")
    }

    public var formattedSize: String {
        guard !isDirectory, contentLength > 0 else { return "" }
        let mb = Double(contentLength) / (1024.0 * 1024.0)
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.1f MB", mb)
    }
}

/// WebDAV 服务器配置持久化仓库
public final class WebDAVServerStore: @unchecked Sendable {
    private static let key = "dashcast.webdav.servers.v1"
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()

    public private(set) var servers: [WebDAVServerConfig]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.servers = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([WebDAVServerConfig].self, from: $0) } ?? []
    }

    public func upsert(_ server: WebDAVServerConfig) {
        if let idx = servers.firstIndex(where: { $0.id == server.id }) {
            servers[idx] = server
        } else {
            servers.append(server)
        }
        persist()
    }

    public func remove(id: String) {
        servers.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? encoder.encode(servers) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// 轻量级 WebDAV PROPFIND 客户端与 XML 解析器
public enum WebDAVClient {
    public enum ClientError: Error, LocalizedError, Sendable {
        case invalidURL
        case httpError(Int)
        case invalidResponse

        public var errorDescription: String? {
            switch self {
            case .invalidURL: return "WebDAV 地址格式无效"
            case .httpError(let code): return "服务器返回错误状态码：HTTP \(code)"
            case .invalidResponse: return "服务器返回了无法解析的目录数据"
            }
        }
    }

    public static func ensureDirectoryTrailingSlash(_ url: URL) -> URL {
        guard !url.absoluteString.hasSuffix("/") else { return url }
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let path = comps?.path, !path.hasSuffix("/") {
            comps?.path = path + "/"
        }
        return comps?.url ?? url
    }

    /// 列出指定 WebDAV 目录下的子文件夹与可播放视频文件
    public static func listDirectory(
        url: URL,
        server: WebDAVServerConfig,
        session: URLSession = .shared
    ) async throws -> [WebDAVEntry] {
        let directoryURL = ensureDirectoryTrailingSlash(url)
        var request = URLRequest(url: directoryURL, timeoutInterval: 20)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let auth = server.authorizationHeaderValue {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:propfind xmlns:D="DAV:">
          <D:prop>
            <D:displayname/>
            <D:resourcetype/>
            <D:getcontentlength/>
            <D:getcontenttype/>
          </D:prop>
        </D:propfind>
        """.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw ClientError.httpError(http.statusCode)
        }

        return parsePropfindXML(data: data, requestURL: directoryURL)
    }

    /// 解析 WebDAV PROPFIND 多状态 XML（兼容 D: / d: / 无前缀命名空间）
    public static func parsePropfindXML(data: Data, requestURL: URL) -> [WebDAVEntry] {
        let dirURL = ensureDirectoryTrailingSlash(requestURL)
        let delegate = PropfindXMLParserDelegate(requestURL: dirURL)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.sortedEntries()
    }
}

private final class PropfindXMLParserDelegate: NSObject, XMLParserDelegate {
    private let requestURL: URL
    private let normalizedRequestPath: String

    private var entries: [WebDAVEntry] = []
    private var inResponse = false
    private var currentElement = ""
    private var textBuffer = ""

    private var currentHref = ""
    private var currentDisplayName = ""
    private var currentIsCollection = false
    private var currentContentLength: Int64 = 0
    private var currentContentType = ""

    init(requestURL: URL) {
        self.requestURL = requestURL
        self.normalizedRequestPath = Self.normalizePath(requestURL.path)
    }

    func sortedEntries() -> [WebDAVEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = Self.localName(elementName)
        currentElement = local
        textBuffer = ""

        if local == "response" {
            inResponse = true
            currentHref = ""
            currentDisplayName = ""
            currentIsCollection = false
            currentContentLength = 0
            currentContentType = ""
        } else if inResponse && local == "collection" {
            currentIsCollection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inResponse {
            textBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = Self.localName(elementName)
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if inResponse {
            switch local {
            case "href":
                currentHref = trimmed
            case "displayname":
                currentDisplayName = trimmed
            case "getcontentlength":
                currentContentLength = Int64(trimmed) ?? 0
            case "getcontenttype":
                currentContentType = trimmed
            case "response":
                finalizeCurrentResponse()
                inResponse = false
            default:
                break
            }
        }
        textBuffer = ""
        currentElement = ""
    }

    private func finalizeCurrentResponse() {
        guard !currentHref.isEmpty,
              let resolvedURL = resolveHref(currentHref, relativeTo: requestURL) else {
            return
        }

        // 跳过目录本身（WebDAV Depth: 1 第一项通常是当前目录）
        if Self.normalizePath(resolvedURL.path) == normalizedRequestPath {
            return
        }

        let isDir = currentIsCollection || currentHref.hasSuffix("/")
        let decodedLast = resolvedURL.lastPathComponent.removingPercentEncoding ?? resolvedURL.lastPathComponent
        let name = !currentDisplayName.isEmpty ? currentDisplayName : decodedLast
        guard !name.isEmpty, name != "/", !name.hasPrefix(".") else { return }

        let entry = WebDAVEntry(
            name: name,
            url: resolvedURL,
            isDirectory: isDir,
            contentLength: currentContentLength,
            contentType: currentContentType
        )
        if entry.isDirectory || entry.isPlayableMedia {
            entries.append(entry)
        }
    }

    private func resolveHref(_ href: String, relativeTo base: URL) -> URL? {
        if let absolute = URL(string: href), absolute.scheme != nil {
            return absolute
        }
        if let relative = URL(string: href, relativeTo: base)?.absoluteURL {
            return relative
        }
        if let encoded = href.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            return URL(string: encoded, relativeTo: base)?.absoluteURL
        }
        return nil
    }

    private static func localName(_ raw: String) -> String {
        if let colon = raw.lastIndex(of: ":") {
            return String(raw[raw.index(after: colon)...]).lowercased()
        }
        return raw.lowercased()
    }

    private static func normalizePath(_ path: String) -> String {
        let decoded = path.removingPercentEncoding ?? path
        let stripped = decoded.hasSuffix("/") && decoded.count > 1 ? String(decoded.dropLast()) : decoded
        return stripped.isEmpty ? "/" : stripped
    }
}
