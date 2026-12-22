import CoreMedia
import CoreVideo
import DashCastCore
import Foundation
import VideoToolbox

/// 主 App 侧手机镜像接收与硬件解码引擎：
/// 1. 在 App Group 目录启动 POSIX AF_UNIX 服务端接收来自 BroadcastExtension 的 H.264 帧流
/// 2. 使用 VideoToolbox `VTDecompressionSession` 硬件解码为 32BGRA CVPixelBuffer
/// 3. 实时输出给 CarPlayMetalVideoView（杜绝丰田 CarLife 转 CarPlay 盒子黑屏）
public final class MirrorReceiverEngine: @unchecked Sendable {
    private let appGroupIdentifier: String
    private let server: MirrorLoopbackServer
    public private(set) var activePort: UInt16 = 0
    private let decodeQueue = DispatchQueue(label: "com.dashcast.mirror.decoder", qos: .userInteractive)

    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var currentSPS: Data?
    private var currentPPS: Data?
    private var currentRotationDegrees: Int = 0
    private var totalFrames: UInt64 = 0
    private var fpsWindowStart: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var fpsWindowFrames: Int = 0
    private var latestFPS: Double = 0
    private var latestWidth: Int = 0
    private var latestHeight: Int = 0

    public var onDecodedFrame: (@Sendable (CVPixelBuffer, Int) -> Void)?
    public var onTelemetryUpdated: (@Sendable (MirrorTelemetry) -> Void)?
    public var onBroadcastStarted: (@Sendable () -> Void)?
    public var onBroadcastStopped: (@Sendable () -> Void)?

    public init(appGroupIdentifier: String) {
        self.appGroupIdentifier = appGroupIdentifier
        self.server = MirrorLoopbackServer(preferredPort: MirrorSocketPaths.defaultLoopbackPort)

        self.server.onConnectionStateChanged = { [weak self] connected in
            guard let self else { return }
            self.decodeQueue.async {
                if connected {
                    self.fpsWindowStart = CFAbsoluteTimeGetCurrent()
                    self.fpsWindowFrames = 0
                    self.onBroadcastStarted?()
                } else {
                    self.teardownDecoder()
                    self.latestFPS = 0
                    self.onBroadcastStopped?()
                }
                self.emitTelemetry(isConnected: connected)
            }
        }

        self.server.onPacket = { [weak self] packet in
            guard let self else { return }
            self.decodeQueue.async {
                self.handlePacket(packet)
            }
        }
    }

    deinit {
        stopListening()
    }

    public func startListening() throws {
        let port = try server.start()
        activePort = port
        MirrorSocketPaths.saveActiveLoopbackPort(port, appGroupIdentifier: appGroupIdentifier)
    }

    public func stopListening() {
        server.stop()
        decodeQueue.async { [weak self] in
            self?.teardownDecoder()
        }
    }

    // MARK: - Packet Handling & Hardware Decoding

    private func handlePacket(_ packet: MirrorPacket) {
        currentRotationDegrees = Int(packet.rotationDegrees)
        if packet.width > 0 && packet.height > 0 {
            latestWidth = Int(packet.width)
            latestHeight = Int(packet.height)
        }

        switch packet.type {
        case .spsPps:
            if let (sps, pps) = MirrorPacket.decodeParameterSets(packet.payload) {
                configureDecoder(sps: sps, pps: pps)
            }
        case .keyFrame, .deltaFrame:
            decodeH264Frame(
                payload: packet.payload,
                ptsMicroseconds: packet.ptsMicroseconds,
                rotationDegrees: Int(packet.rotationDegrees)
            )
        case .orientation:
            emitTelemetry(isConnected: true)
        case .heartbeat:
            break
        case .stop:
            teardownDecoder()
            latestFPS = 0
            onBroadcastStopped?()
            emitTelemetry(isConnected: false)
        }
    }

    private func configureDecoder(sps: Data, pps: Data) {
        // SPS/PPS 未变化且解码器正常时直接复用，彻底避免每秒 IDR 前重建解码器导致的周期性卡顿
        if decompressionSession != nil, currentSPS == sps, currentPPS == pps {
            return
        }
        teardownDecoder()

        var newFormatDesc: CMVideoFormatDescription?
        let status: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                guard let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                      let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
                    return kCMFormatDescriptionError_InvalidParameter
                }
                let pointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
                let sizes: [Int] = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { ptrBuf in
                    sizes.withUnsafeBufferPointer { sizeBuf in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 2,
                            parameterSetPointers: ptrBuf.baseAddress!,
                            parameterSetSizes: sizeBuf.baseAddress!,
                            nalUnitHeaderLength: 4,
                            formatDescriptionOut: &newFormatDesc
                        )
                    }
                }
            }
        }

        guard status == noErr, let formatDesc = newFormatDesc else { return }
        formatDescription = formatDesc

        let destAttributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey: true
        ]

        var session: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDesc,
            decoderSpecification: nil,
            imageBufferAttributes: destAttributes as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &session
        )

        if createStatus == noErr {
            decompressionSession = session
            currentSPS = sps
            currentPPS = pps
        }
    }

    private func decodeH264Frame(payload: Data, ptsMicroseconds: UInt64, rotationDegrees: Int) {
        guard let session = decompressionSession,
              let formatDesc = formatDescription,
              !payload.isEmpty else {
            return
        }

        var blockBuffer: CMBlockBuffer?
        let length = payload.count
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else { return }

        let copyStatus = payload.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: length
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return }

        var sampleSize = length
        var timing = CMSampleTimingInfo(
            duration: CMTime.invalid,
            presentationTimeStamp: CMTime(value: CMTimeValue(ptsMicroseconds), timescale: 1_000_000),
            decodeTimeStamp: CMTime.invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return }

        var infoFlags = VTDecodeInfoFlags()
        VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [._EnableAsynchronousDecompression],
            infoFlagsOut: &infoFlags
        ) { [weak self] status, _, imageBuffer, _, _ in
            guard status == noErr, let pixelBuffer = imageBuffer, let self else { return }
            self.onDecodedFrame?(pixelBuffer, rotationDegrees)
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            self.decodeQueue.async {
                self.recordDecodedFrameMetrics(width: w, height: h)
            }
        }
    }

    private func recordDecodedFrameMetrics(width: Int, height: Int) {
        totalFrames += 1
        fpsWindowFrames += 1
        latestWidth = width
        latestHeight = height

        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - fpsWindowStart
        if elapsed >= 0.8 {
            latestFPS = Double(fpsWindowFrames) / elapsed
            fpsWindowStart = now
            fpsWindowFrames = 0
            emitTelemetry(isConnected: true)
        }
    }

    private func emitTelemetry(isConnected: Bool) {
        let telemetry = MirrorTelemetry(
            isBroadcasting: isConnected,
            isConnectedToExtension: isConnected,
            width: latestWidth,
            height: latestHeight,
            fps: latestFPS,
            rotationDegrees: currentRotationDegrees,
            totalFramesReceived: totalFrames
        )
        onTelemetryUpdated?(telemetry)
    }

    private func teardownDecoder() {
        if let session = decompressionSession {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        decompressionSession = nil
        formatDescription = nil
        currentSPS = nil
        currentPPS = nil
    }
}
