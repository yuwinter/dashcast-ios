import Foundation

/// 手机端与 CarPlay 端共享的状态协调器（纯状态机，可在 macOS/iOS 无依赖单测）
public final class SessionCoordinator: @unchecked Sendable {
    public private(set) var state: DashCastSessionState {
        didSet {
            if oldValue != state {
                onStateChange?(state)
            }
        }
    }

    public var onStateChange: ((DashCastSessionState) -> Void)?

    public init(initialState: DashCastSessionState = DashCastSessionState()) {
        self.state = initialState
    }

    public func setCarPlayConnection(connected: Bool, screenSizeDescription: String = "") {
        state.isCarPlayConnected = connected
        state.carPlayScreenSizeDescription = connected ? screenSizeDescription : ""
    }

    public func selectTab(_ tab: DashCastTab) {
        state.activeTab = tab
    }

    public func startTV(channel: TVChannel) {
        // 切入电视播放时退出手机镜像投影
        if state.projectionMode == .mirror {
            state.mirrorTelemetry.isBroadcasting = false
        }
        state.projectionMode = .tv(
            channelID: channel.id,
            channelName: channel.name,
            sourceMode: channel.sourceMode
        )
        state.isTVPlaying = true
        state.tvStatusMessage = state.isCarPlayConnected
            ? "正在车机播放 · \(channel.name)"
            : "已就绪（连上车机自动投屏）"
    }

    public func pauseTV(channelName: String? = nil) {
        state.isTVPlaying = false
        if let channelName {
            state.tvStatusMessage = "已暂停 · \(channelName)"
        } else {
            state.tvStatusMessage = "已暂停"
        }
    }

    public func updateTVStatus(_ message: String, isPlaying: Bool) {
        state.tvStatusMessage = message
        state.isTVPlaying = isPlaying
    }

    public func startMedia(title: String, sourceLabel: String) {
        state.isTVPlaying = false
        if state.projectionMode == .mirror {
            state.mirrorTelemetry.isBroadcasting = false
        }
        state.projectionMode = .media(title: title, sourceLabel: sourceLabel)
    }

    public func startBrowser(urlString: String, title: String) {
        state.isTVPlaying = false
        state.projectionMode = .browser(urlString: urlString, title: title)
    }

    public func startMirroring() {
        state.isTVPlaying = false
        state.projectionMode = .mirror
        state.mirrorTelemetry.isBroadcasting = true
    }

    public func updateMirrorTelemetry(_ transform: (inout MirrorTelemetry) -> Void) {
        transform(&state.mirrorTelemetry)
    }

    public func stopMirroring() {
        state.mirrorTelemetry.isBroadcasting = false
        state.mirrorTelemetry.isConnectedToExtension = false
        state.mirrorTelemetry.fps = 0
        if state.projectionMode == .mirror {
            state.projectionMode = .standby
        }
    }

    public func returnToStandby() {
        state.isTVPlaying = false
        state.mirrorTelemetry.isBroadcasting = false
        state.projectionMode = .standby
    }
}
