import AVFoundation
import Foundation

/// 手机镜像期间的后台保活管理器。
/// 开启手机镜像后用户会切到微信/抖音/地图等其他 App，通过轻量级静音音频播放会话避免系统挂起主进程，
/// 从而保持主 App 持续从 BroadcastExtension 收流并推送到 CarPlay 车机屏幕。
@MainActor
public final class BackgroundKeepAliveManager {
    private var silentPlayer: AVAudioPlayer?
    public private(set) var isActive: Bool = false

    public init() {}

    public func start() {
        guard !isActive else { return }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true)

            let wavData = Self.makeSilentWAVData(durationSeconds: 1.0, sampleRate: 8000)
            let player = try AVAudioPlayer(data: wavData)
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()

            silentPlayer = player
            isActive = true
        } catch {
            isActive = false
        }
    }

    public func stop() {
        silentPlayer?.stop()
        silentPlayer = nil
        isActive = false
    }

    /// 内存生成 1 秒 8kHz 16-bit 单声道全静音 WAV（仅 ~16KB，零磁盘占用）
    private static func makeSilentWAVData(durationSeconds: Double, sampleRate: UInt32) -> Data {
        let numSamples = UInt32(Double(sampleRate) * durationSeconds)
        let dataSize = numSamples * 2
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.appendLittleEndian(UInt32(16))       // PCM subchunk size
        data.appendLittleEndian(UInt16(1))        // PCM format
        data.appendLittleEndian(UInt16(1))        // Mono
        data.appendLittleEndian(sampleRate)       // Sample rate
        data.appendLittleEndian(sampleRate * 2)   // Byte rate
        data.appendLittleEndian(UInt16(2))        // Block align
        data.appendLittleEndian(UInt16(16))       // Bits per sample
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
