import Foundation

/// 当前正在投射到车机大屏的模式
public enum CarPlayProjectionMode: Equatable, Sendable {
    case standby
    case tv(channelID: String, channelName: String, sourceMode: TVSourceMode)
    case media(title: String, sourceLabel: String)
    case browser(urlString: String, title: String)
    case mirror
}

/// 手机镜像实时遥测信息
public struct MirrorTelemetry: Equatable, Sendable {
    public var isBroadcasting: Bool
    public var isConnectedToExtension: Bool
    public var width: Int
    public var height: Int
    public var fps: Double
    public var rotationDegrees: Int
    public var totalFramesReceived: UInt64

    public init(
        isBroadcasting: Bool = false,
        isConnectedToExtension: Bool = false,
        width: Int = 0,
        height: Int = 0,
        fps: Double = 0,
        rotationDegrees: Int = 0,
        totalFramesReceived: UInt64 = 0
    ) {
        self.isBroadcasting = isBroadcasting
        self.isConnectedToExtension = isConnectedToExtension
        self.width = width
        self.height = height
        self.fps = fps
        self.rotationDegrees = rotationDegrees
        self.totalFramesReceived = totalFramesReceived
    }

    public var resolutionText: String {
        guard width > 0 && height > 0 else { return "--" }
        return "\(width)×\(height)"
    }
}

/// CarPlay 车机连接与全局投影状态快照
public struct DashCastSessionState: Equatable, Sendable {
    public var isCarPlayConnected: Bool
    public var carPlayScreenSizeDescription: String
    public var activeTab: DashCastTab
    public var projectionMode: CarPlayProjectionMode
    public var isTVPlaying: Bool
    public var tvStatusMessage: String
    public var mirrorTelemetry: MirrorTelemetry

    public init(
        isCarPlayConnected: Bool = false,
        carPlayScreenSizeDescription: String = "",
        activeTab: DashCastTab = .tv,
        projectionMode: CarPlayProjectionMode = .standby,
        isTVPlaying: Bool = false,
        tvStatusMessage: String = "选一个频道开始",
        mirrorTelemetry: MirrorTelemetry = MirrorTelemetry()
    ) {
        self.isCarPlayConnected = isCarPlayConnected
        self.carPlayScreenSizeDescription = carPlayScreenSizeDescription
        self.activeTab = activeTab
        self.projectionMode = projectionMode
        self.isTVPlaying = isTVPlaying
        self.tvStatusMessage = tvStatusMessage
        self.mirrorTelemetry = mirrorTelemetry
    }
}
