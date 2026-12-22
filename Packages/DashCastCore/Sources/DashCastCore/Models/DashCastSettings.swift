import Foundation

/// 车机视频渲染模式（针对 CarLife 转 CarPlay 盒子防黑屏专项优化）
public enum VideoRenderEngineMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Metal 零拷贝帧绘（MTKView + CVMetalTextureCache），最兼容丰田/CarLife 转 CarPlay 盒子，杜绝黑屏
    case metalCompatible
    /// 原生 AVPlayerLayer / AVSampleBufferDisplayLayer
    case nativeLayer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .metalCompatible: return "兼容性 Metal 帧绘（推荐盒子）"
        case .nativeLayer: return "原生视频图层"
        }
    }
}

/// 网页投射至车机的方式
public enum WebProjectionMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// 将 WKWebView 直接挂载到 CarPlay CPWindow
    case directWebView
    /// 离屏渲染 WKWebView 并以帧捕方式推送到车机 Metal 画布（彻底兼容不支持跨进程 Web 瓦片的车机盒子）
    case frameCapture

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .directWebView: return "网页直挂车机"
        case .frameCapture: return "兼容帧捕投屏（防黑屏）"
        }
    }
}

/// 画面缩放填充模式
public enum VideoAspectMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case aspectFit
    case aspectFill

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .aspectFit: return "适应屏幕（完整画面）"
        case .aspectFill: return "铺满屏幕（去黑边）"
        }
    }
}

/// 手机镜像画质与帧率档位（严控 ReplayKit 50MB 内存限制）
public enum MirrorQualityPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case smooth720p30
    case crisp1080p30
    case fluid720p60

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smooth720p30: return "流畅 720p · 30fps（省电低延迟）"
        case .crisp1080p30: return "高清 1080p · 30fps（推荐）"
        case .fluid720p60: return "高帧 720p · 60fps"
        }
    }

    public var maxLongEdge: Int {
        switch self {
        case .smooth720p30, .fluid720p60: return 1280
        case .crisp1080p30: return 1920
        }
    }

    public var targetFPS: Int {
        switch self {
        case .smooth720p30, .crisp1080p30: return 30
        case .fluid720p60: return 60
        }
    }

    public var bitrateBps: Int {
        switch self {
        case .smooth720p30: return 3_500_000
        case .crisp1080p30: return 6_000_000
        case .fluid720p60: return 5_000_000
        }
    }
}

/// 全局设置模型（与 App Group 共享，供主 App 与 BroadcastExtension 同步）
public struct DashCastSettings: Codable, Equatable, Sendable {
    public static let minAudioVideoDelay: Double = -1.0
    public static let maxAudioVideoDelay: Double = 5.0

    public var deviceName: String
    public var videoRenderMode: VideoRenderEngineMode
    public var webProjectionMode: WebProjectionMode
    public var aspectMode: VideoAspectMode
    public var mirrorQuality: MirrorQualityPreset
    /// 音画同步微调（秒）：-1.0s ~ +5.0s（正值表示延迟画面以对齐蓝牙音频延迟）
    public var audioVideoSyncOffsetSeconds: Double
    public var defaultUserAgentMode: BrowserUserAgentMode
    public var restoreLastBrowserPage: Bool
    public var keepAliveInBackgroundDuringMirror: Bool
    public var frameCaptureFPS: Int

    public init(
        deviceName: String = DashCastSettings.generateDefaultDeviceName(),
        videoRenderMode: VideoRenderEngineMode = .metalCompatible,
        webProjectionMode: WebProjectionMode = .frameCapture,
        aspectMode: VideoAspectMode = .aspectFit,
        mirrorQuality: MirrorQualityPreset = .crisp1080p30,
        audioVideoSyncOffsetSeconds: Double = 0.0,
        defaultUserAgentMode: BrowserUserAgentMode = .mobile,
        restoreLastBrowserPage: Bool = true,
        keepAliveInBackgroundDuringMirror: Bool = true,
        frameCaptureFPS: Int = 15
    ) {
        self.deviceName = deviceName
        self.videoRenderMode = videoRenderMode
        self.webProjectionMode = webProjectionMode
        self.aspectMode = aspectMode
        self.mirrorQuality = mirrorQuality
        self.audioVideoSyncOffsetSeconds = Self.clampSyncOffset(audioVideoSyncOffsetSeconds)
        self.defaultUserAgentMode = defaultUserAgentMode
        self.restoreLastBrowserPage = restoreLastBrowserPage
        self.keepAliveInBackgroundDuringMirror = keepAliveInBackgroundDuringMirror
        self.frameCaptureFPS = min(max(frameCaptureFPS, 5), 30)
    }

    public static func clampSyncOffset(_ seconds: Double) -> Double {
        let clamped = min(max(seconds, minAudioVideoDelay), maxAudioVideoDelay)
        return (clamped * 10.0).rounded() / 10.0
    }

    public static func generateDefaultDeviceName() -> String {
        let suffix = Int.random(in: 1000...9999)
        return "DashCast-\(suffix)"
    }
}
