import CoreMedia
import CoreVideo
import DashCastCore
import Foundation
import VideoToolbox

/// 运行在 ReplayKit Broadcast Upload Extension 内的低内存 H.264 硬件编码器。
/// - 严格控制在 iOS 扩展 50 MB 内存红线内（硬件编码 + 不缓存历史帧 + 无 B 帧）
/// - 自动将 iPhone 18 Pro Max 超高分辨率按预设等比缩放至 720p/1080p 偶数尺寸
/// - 每个 IDR 关键帧前自动附带 SPS/PPS 参数集，确保车机端随时重连即可秒出画面
final class H264HardwareEncoder: @unchecked Sendable {
    struct EncodedFrame: Sendable {
        let isKeyFrame: Bool
        let sps: Data?
        let pps: Data?
        let avccData: Data
        let width: UInt16
        let height: UInt16
        let rotationDegrees: UInt16
        let ptsMicroseconds: UInt64
    }

    private var session: VTCompressionSession?
    private var encodedWidth: Int32 = 0
    private var encodedHeight: Int32 = 0
    private let preset: MirrorQualityPreset
    private let onEncodedFrame: @Sendable (EncodedFrame) -> Void

    init(preset: MirrorQualityPreset, onEncodedFrame: @escaping @Sendable (EncodedFrame) -> Void) {
        self.preset = preset
        self.onEncodedFrame = onEncodedFrame
    }

    deinit {
        invalidate()
    }

    func encode(pixelBuffer: CVPixelBuffer, pts: CMTime, rotationDegrees: UInt16 = 0, forceKeyFrame: Bool = false) {
        let srcWidth = CVPixelBufferGetWidth(pixelBuffer)
        let srcHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard srcWidth > 0 && srcHeight > 0 else { return }

        let (targetW, targetH) = computeTargetDimensions(srcWidth: srcWidth, srcHeight: srcHeight)
        if session == nil || encodedWidth != targetW || encodedHeight != targetH {
            setupSession(width: targetW, height: targetH)
        }

        guard let session else { return }

        var frameProperties: CFDictionary?
        if forceKeyFrame {
            frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }

        let ptsSeconds = CMTimeGetSeconds(pts)
        let ptsMicros = ptsSeconds.isFinite && ptsSeconds >= 0 ? UInt64(ptsSeconds * 1_000_000) : 0
        let widthU16 = UInt16(clamping: Int(targetW))
        let heightU16 = UInt16(clamping: Int(targetH))

        VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: frameProperties,
            infoFlagsOut: nil
        ) { [weak self] status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer, let self else { return }
            self.handleEncodedSampleBuffer(
                sampleBuffer,
                width: widthU16,
                height: heightU16,
                rotationDegrees: rotationDegrees,
                ptsMicroseconds: ptsMicros
            )
        }
    }

    func invalidate() {
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        session = nil
        encodedWidth = 0
        encodedHeight = 0
    }

    // MARK: - Private

    private func computeTargetDimensions(srcWidth: Int, srcHeight: Int) -> (Int32, Int32) {
        let longEdge = max(srcWidth, srcHeight)
        let scale = longEdge > preset.maxLongEdge
            ? Double(preset.maxLongEdge) / Double(longEdge)
            : 1.0
        // H.264 编码器要求宽高为偶数
        let w = max(2, Int(Double(srcWidth) * scale) & ~1)
        let h = max(2, Int(Double(srcHeight) * scale) & ~1)
        return (Int32(w), Int32(h))
    }

    private func setupSession(width: Int32, height: Int32) {
        invalidate()

        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &newSession
        )
        guard status == noErr, let session = newSession else { return }

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Main_AutoLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: preset.targetFPS as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: preset.targetFPS as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: 1.0 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: preset.bitrateBps as CFNumber)

        let bytesPerSecond = preset.bitrateBps / 4
        let dataRateLimits: [Int] = [bytesPerSecond, 1]
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: dataRateLimits as CFArray)

        VTCompressionSessionPrepareToEncodeFrames(session)

        self.session = session
        self.encodedWidth = width
        self.encodedHeight = height
    }

    private func handleEncodedSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        width: UInt16,
        height: UInt16,
        rotationDegrees: UInt16,
        ptsMicroseconds: UInt64
    ) {
        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        let isKeyFrame = checkIsKeyFrame(sampleBuffer)
        var spsData: Data?
        var ppsData: Data?

        if isKeyFrame, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            spsData = extractParameterSet(formatDesc: formatDesc, index: 0)
            ppsData = extractParameterSet(formatDesc: formatDesc, index: 1)
        }

        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            dataBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let dataPointer, totalLength > 0 else { return }

        let avccData = Data(bytes: dataPointer, count: totalLength)
        onEncodedFrame(EncodedFrame(
            isKeyFrame: isKeyFrame,
            sps: spsData,
            pps: ppsData,
            avccData: avccData,
            width: width,
            height: height,
            rotationDegrees: rotationDegrees,
            ptsMicroseconds: ptsMicroseconds
        ))
    }

    private func checkIsKeyFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [Any],
              let first = attachments.first as? NSDictionary else {
            return true
        }
        let notSync = (first[kCMSampleAttachmentKey_NotSync as String] as? NSNumber)?.boolValue ?? false
        return !notSync
    }

    private func extractParameterSet(formatDesc: CMVideoFormatDescription, index: Int) -> Data? {
        var pointer: UnsafePointer<UInt8>?
        var size: Int = 0
        let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            formatDesc,
            parameterSetIndex: index,
            parameterSetPointerOut: &pointer,
            parameterSetSizeOut: &size,
            parameterSetCountOut: nil,
            nalUnitHeaderLengthOut: nil
        )
        guard status == noErr, let pointer, size > 0 else { return nil }
        return Data(bytes: pointer, count: size)
    }
}
