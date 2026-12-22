import Foundation

/// 网址规范化工具（支持裸域名、IP、协议补全、关键词搜索与内置离线页面）
public enum URLNormalizer {
    public static let offline2048Scheme = "dashcast://game2048"

    public static func normalize(_ rawInput: String) -> URL? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased() == "2048" || trimmed.lowercased() == offline2048Scheme {
            return URL(string: offline2048Scheme)
        }

        if let existing = URL(string: trimmed),
           let scheme = existing.scheme?.lowercased(),
           ["http", "https", "dashcast"].contains(scheme),
           existing.host?.isEmpty == false {
            return existing
        }

        // 若无空格且包含点或 localhost，视作域名/IP 补全协议
        let looksLikeHost = !trimmed.contains(" ") && (
            trimmed.contains(".") ||
            trimmed.lowercased().hasPrefix("localhost")
        )
        if looksLikeHost {
            let scheme = trimmed.lowercased().hasPrefix("localhost") || isPrivateIPPrefix(trimmed)
                ? "http://"
                : "https://"
            if let url = URL(string: scheme + trimmed) {
                return url
            }
        }

        // 其余视作搜索词
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            return URL(string: "https://m.baidu.com/s?word=\(encoded)")
        }
        return nil
    }

    /// 供地址栏展示的简短域名（例如 https://v.qq.com/x/ -> v.qq.com）
    public static func displayAddress(for urlString: String) -> String {
        if urlString == offline2048Scheme {
            return "2048（内置离线）"
        }
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else {
            return urlString
        }
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if let port = url.port {
            return "\(cleanHost):\(port)"
        }
        return cleanHost
    }

    private static func isPrivateIPPrefix(_ value: String) -> Bool {
        value.hasPrefix("192.168.") || value.hasPrefix("10.") || value.hasPrefix("127.")
    }
}

/// 浏览器常用站点、自定义书签及上次访问页存储
public final class BrowserBookmarkStore: @unchecked Sendable {
    private enum Keys {
        static let customSites = "dashcast.browser.customSites.v1"
        static let lastURL = "dashcast.browser.lastURL.v1"
        static let history = "dashcast.browser.history.v1"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public let builtInSites: [BrowserSite]
    public private(set) var customSites: [BrowserSite]
    public private(set) var lastURLString: String
    public private(set) var recentURLs: [String]

    /// 与参考截图一致的 8 个默认常用站点
    public static let defaultBuiltInSites: [BrowserSite] = [
        BrowserSite(id: "site-ysp", title: "央视频", urlString: "https://www.yangshipin.cn/tv/home", isBuiltIn: true),
        BrowserSite(id: "site-iqiyi", title: "爱奇艺", urlString: "https://m.iqiyi.com", isBuiltIn: true),
        BrowserSite(id: "site-bilibili", title: "哔哩哔哩", urlString: "https://m.bilibili.com", isBuiltIn: true),
        BrowserSite(id: "site-tencent", title: "腾讯视频", urlString: "https://v.qq.com", isBuiltIn: true),
        BrowserSite(id: "site-youku", title: "优酷", urlString: "https://m.youku.com", isBuiltIn: true),
        BrowserSite(id: "site-douyin", title: "抖音", urlString: "https://www.douyin.com", isBuiltIn: true),
        BrowserSite(id: "site-mgtv", title: "芒果 TV", urlString: "https://m.mgtv.com", isBuiltIn: true),
        BrowserSite(
            id: "site-2048",
            title: "2048",
            urlString: URLNormalizer.offline2048Scheme,
            bundledResourceName: "game2048",
            isBuiltIn: true
        )
    ]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.builtInSites = Self.defaultBuiltInSites
        self.customSites = defaults.data(forKey: Keys.customSites)
            .flatMap { try? JSONDecoder().decode([BrowserSite].self, from: $0) } ?? []
        self.lastURLString = defaults.string(forKey: Keys.lastURL) ?? "https://v.qq.com"
        self.recentURLs = defaults.stringArray(forKey: Keys.history) ?? []
    }

    public var allSites: [BrowserSite] {
        builtInSites + customSites
    }

    public func recordVisit(_ urlString: String) {
        let normalized = URLNormalizer.normalize(urlString)?.absoluteString ?? urlString
        lastURLString = normalized
        defaults.set(normalized, forKey: Keys.lastURL)

        recentURLs.removeAll { $0 == normalized }
        recentURLs.insert(normalized, at: 0)
        if recentURLs.count > 20 {
            recentURLs = Array(recentURLs.prefix(20))
        }
        defaults.set(recentURLs, forKey: Keys.history)
    }

    @discardableResult
    public func addCustomSite(title: String, rawURL: String) -> BrowserSite? {
        guard let normalizedURL = URLNormalizer.normalize(rawURL) else { return nil }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty
            ? URLNormalizer.displayAddress(for: normalizedURL.absoluteString)
            : cleanTitle
        let site = BrowserSite(
            title: resolvedTitle,
            urlString: normalizedURL.absoluteString,
            isBuiltIn: false
        )
        customSites.append(site)
        persistCustomSites()
        return site
    }

    public func removeCustomSite(id: String) {
        customSites.removeAll { $0.id == id }
        persistCustomSites()
    }

    public func clearHistory() {
        recentURLs = []
        defaults.removeObject(forKey: Keys.history)
    }

    private func persistCustomSites() {
        if let data = try? encoder.encode(customSites) {
            defaults.set(data, forKey: Keys.customSites)
        }
    }
}
