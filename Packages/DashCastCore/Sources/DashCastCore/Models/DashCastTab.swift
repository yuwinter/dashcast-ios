import Foundation

/// 底部导航栏 Tab 定义。
/// 当前精简为 3 个核心 Tab（电视 / 浏览器 / 手机镜像），并预留视频与照片扩展位。
public enum DashCastTab: String, CaseIterable, Codable, Sendable, Identifiable {
    case tv
    case browser
    case mirror
    // Reserved slots for future expansion (not shown in primary 3-tab bar by default)
    case video
    case photos

    public var id: String { rawValue }

    /// 主导航 4 Tab 列表（激活「视频」Tab，集成 本地视频 / WebDAV / DLNA 投屏）
    public static let primaryTabs: [DashCastTab] = [.tv, .video, .browser, .mirror]

    /// 预留扩展 Tab 列表
    public static let reservedTabs: [DashCastTab] = [.photos]

    public var title: String {
        switch self {
        case .tv: return "电视"
        case .browser: return "浏览器"
        case .mirror: return "手机镜像"
        case .video: return "视频"
        case .photos: return "照片"
        }
    }

    public var systemImage: String {
        switch self {
        case .tv: return "play.rectangle.fill"
        case .browser: return "safari.fill"
        case .mirror: return "iphone.radiowaves.left.and.right"
        case .video: return "film.stack"
        case .photos: return "photo.on.rectangle.angled"
        }
    }
}
