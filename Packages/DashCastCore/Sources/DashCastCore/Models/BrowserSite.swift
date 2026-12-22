import Foundation

/// 浏览器常用站点与自定义书签模型
public struct BrowserSite: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var urlString: String
    /// 是否加载应用内置离线网页资源（如内置 game2048.html）
    public var bundledResourceName: String?
    public var isBuiltIn: Bool

    public init(
        id: String = UUID().uuidString,
        title: String,
        urlString: String,
        bundledResourceName: String? = nil,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.bundledResourceName = bundledResourceName
        self.isBuiltIn = isBuiltIn
    }
}

/// 浏览器 User-Agent 预设
public enum BrowserUserAgentMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case mobile
    case desktop

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mobile: return "移动版网页"
        case .desktop: return "桌面版网页"
        }
    }

    public var userAgentString: String {
        switch self {
        case .mobile:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        case .desktop:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        }
    }
}
