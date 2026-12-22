import CoreMedia
import DashCastCore
import Foundation
import ImageIO
import ReplayKit

/// DashCast ReplayKit Broadcast Upload Extension 入口。
/// 负责捕获整机屏幕视频帧与旋转方向，硬编码为 H.264 后经 App Group Unix Socket 发送给主 App。
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private let sendQueue = DispatchQueue(label: "com.dashcast.broadcast.sender", qos: .userInteractive)
    private let stateLock = NSLock()
    private var socketClient: MirrorLoopbackClient?
    private var encoder: H264HardwareEncoder?
    private var lastFrameTimestamp: CFAbsoluteTime = 0
    private var minFrameInterval: CFAbsoluteTime = 1.0 / 30.0
    private var currentRotationDegrees: UInt16 = 0
    private var lastReconnectAttempt: CFAbsoluteTime = 0
    private var needsForceKeyFrame = true

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let appGroup = (Bundle.main.infoDictionary?["DashCastAppGroup"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "group.com.car.dashcast"

        let settings = SettingsStore(appGroupIdentifier: appGroup).settings
        let preset = settings.mirrorQuality
        minFrameInterval = 1.0 / Double(max(preset.targetFPS, 15))

        let client = MirrorLoopbackClient {
            MirrorSocketPaths.loadActiveLoopbackPort(appGroupIdentifier: appGroup)
        }
        self.socketClient = client
        try? client.connect()

        stateLock.withLock { self.needsForceKeyFrame = true }
        self.encoder = H264HardwareEncoder(preset: preset) { [weak self] frame in
            guard let self else { return }
            self.sendQueue.async {
                self.transmit(frame)
            }
        }
    }

    override func broadcastPaused() {
        // 保持连接等待恢复
    }

    override func broadcastResumed() {
        stateLock.withLock { self.needsForceKeyFrame = true }
    }

    override func broadcastFinished() {
        encoder?.invalidate()
        encoder = nil
        if let client = socketClient {
            try? client.send(MirrorPacket(type: .stop))
            client.disconnect()
        }
        socketClient = nil
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastFrameTimestamp < minFrameInterval * 0.85 {
            return
        }
        lastFrameTimestamp = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        if let orientationAttachment = CMGetAttachment(
            sampleBuffer,
            key: RPVideoSampleOrientationKey as CFString,
            attachmentModeOut: nil
        ) as? NSNumber,
           let cgOrientation = CGImagePropertyOrientation(rawValue: orientationAttachment.uint32Value) {
            currentRotationDegrees = Self.rotationDegrees(for: cgOrientation)
        }

        let forceKey: Bool = stateLock.withLock {
            let value = needsForceKeyFrame
            needsForceKeyFrame = false
            return value
        }

        encoder?.encode(
            pixelBuffer: pixelBuffer,
            pts: pts,
            rotationDegrees: currentRotationDegrees,
            forceKeyFrame: forceKey
        )
    }

    private func transmit(_ frame: H264HardwareEncoder.EncodedFrame) {
        guard let client = socketClient else { return }

        if !client.isConnected {
            let now = CFAbsoluteTimeGetCurrent()
            guard now - lastReconnectAttempt >= 0.5 else { return }
            lastReconnectAttempt = now
            do {
                try client.connect()
                stateLock.withLock { needsForceKeyFrame = true }
            } catch {
                return
            }
        }

        do {
            if frame.isKeyFrame, let sps = frame.sps, let pps = frame.pps {
                let spsPpsPacket = MirrorPacket(
                    type: .spsPps,
                    rotationDegrees: frame.rotationDegrees,
                    width: frame.width,
                    height: frame.height,
                    ptsMicroseconds: frame.ptsMicroseconds,
                    payload: MirrorPacket.encodeParameterSets(sps: sps, pps: pps)
                )
                try client.send(spsPpsPacket)
            }

            let videoPacket = MirrorPacket(
                type: frame.isKeyFrame ? .keyFrame : .deltaFrame,
                rotationDegrees: frame.rotationDegrees,
                width: frame.width,
                height: frame.height,
                ptsMicroseconds: frame.ptsMicroseconds,
                payload: frame.avccData
            )
            try client.send(videoPacket)
        } catch {
            // 发送失败时自动断开，下一关键帧重新建连，绝不积压缓冲避免突破 50MB 内存限制
            client.disconnect()
            stateLock.withLock { needsForceKeyFrame = true }
        }
    }

    private static func rotationDegrees(for orientation: CGImagePropertyOrientation) -> UInt16 {
        switch orientation {
        case .up, .upMirrored: return 0
        case .right, .rightMirrored: return 90
        case .down, .downMirrored: return 180
        case .left, .leftMirrored: return 270
        }
    }
}
