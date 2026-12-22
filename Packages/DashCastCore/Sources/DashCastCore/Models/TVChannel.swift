import Foundation

/// 电视页来源模式：央视频内置频道 / 自定义 M3U 直播源
public enum TVSourceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case yangshipin
    case m3u

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .yangshipin: return "央视频"
        case .m3u: return "直播源（M3U）"
        }
    }
}

/// 单个电视频道模型，兼容央视频官方页与直链 HLS/M3U 流
public struct TVChannel: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var group: String
    public var sourceMode: TVSourceMode
    /// 央视频官方频道 pid（如 600002516 对应四川卫视）
    public var yangshipinPID: String?
    /// 网页播放页地址（通常为 https://www.yangshipin.cn/tv/home?pid=...）
    public var webPageURL: String?
    /// 直接可由 AVPlayer 播放的流地址（HLS .m3u8 / HTTP-FLV 转流 / MP4 等）
    public var streamURL: String?
    public var logoURL: String?
    public var tvgID: String?
    public var userAgent: String?
    public var referer: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        group: String = "默认分组",
        sourceMode: TVSourceMode,
        yangshipinPID: String? = nil,
        webPageURL: String? = nil,
        streamURL: String? = nil,
        logoURL: String? = nil,
        tvgID: String? = nil,
        userAgent: String? = nil,
        referer: String? = nil
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.sourceMode = sourceMode
        self.yangshipinPID = yangshipinPID
        self.webPageURL = webPageURL
        self.streamURL = streamURL
        self.logoURL = logoURL
        self.tvgID = tvgID
        self.userAgent = userAgent
        self.referer = referer
    }

    /// 央视频网页直达 URL（自动根据 pid 拼接或返回自定义 webPageURL）
    public var resolvedWebURL: URL? {
        if let webPageURL, !webPageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(string: webPageURL)
        }
        if let pid = yangshipinPID, !pid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(string: "https://www.yangshipin.cn/tv/home?pid=\(pid)")
        }
        return nil
    }

    /// 原生流直链 URL
    public var resolvedStreamURL: URL? {
        guard let streamURL, !streamURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return URL(string: streamURL)
    }

    /// 是否优先使用原生 AVPlayer 播放（用户绑定了直链或来自 M3U 源）
    public var prefersNativeStream: Bool {
        resolvedStreamURL != nil
    }
}

/// M3U 直播源订阅配置
public struct M3USourceSubscription: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var sourceURL: String?
    public var isLocalImport: Bool
    public var updatedAt: Date
    public var channelCount: Int
    public var userAgent: String?
    public var referer: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        sourceURL: String? = nil,
        isLocalImport: Bool = false,
        updatedAt: Date = Date(),
        channelCount: Int = 0,
        userAgent: String? = nil,
        referer: String? = nil
    ) {
        self.id = id
        self.name = name
        self.sourceURL = sourceURL
        self.isLocalImport = isLocalImport
        self.updatedAt = updatedAt
        self.channelCount = channelCount
        self.userAgent = userAgent
        self.referer = referer
    }
}
