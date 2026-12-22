import AVFoundation
import CoreVideo
import DashCastCore
import Foundation
import UIKit

/// 通用点播媒体播放引擎（服务于 本地视频 / WebDAV 网盘 NAS / DLNA 投屏）：
/// - 支持断点续播定位、倍速（0.75x ~ 2.0x）、快进/快退与进度拖动
/// - 与电视引擎共用同一套 AVPlayerItemVideoOutput -> Metal 防黑屏管线及 -1s ~ +5s 音画延时微调
@MainActor
public final class MediaPlaybackEngine: NSObject {
    public let player = AVPlayer()

    public private(set) var currentMediaKey: String?
    public private(set) var currentTitle: String = ""
    public private(set) var currentSourceLabel: String = ""
    public private(set) var isPlaying: Bool = false
    public private(set) var currentPositionSeconds: Double = 0
    public private(set) var durationSeconds: Double = 0
    public private(set) var playbackRate: Float = 1.0

    public var audioVideoSyncOffsetSeconds: Double = 0.0

    public var onPixelBufferFrame: ((CVPixelBuffer) -> Void)?
    public var onProgressChanged: ((String?, Double, Double, Bool) -> Void)?
    public var onStatusMessage: ((String) -> Void)?

    private var videoOutput: AVPlayerItemVideoOutput?
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    nonisolated(unsafe) private var timeObserver: Any?
    nonisolated(unsafe) private var endObserver: NSObjectProtocol?
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var pendingResumeSeconds: Double = 0

    private struct DelayedFrame {
        let deliverAt: CFTimeInterval
        let buffer: CVPixelBuffer
    }
    private var delayQueue: [DelayedFrame] = []

    public override init() {
        super.init()
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let secs = CMTimeGetSeconds(time)
            Task { @MainActor [weak self] in
                guard let self, secs.isFinite else { return }
                self.currentPositionSeconds = max(0, secs)
                if let item = self.player.currentItem {
                    let dur = CMTimeGetSeconds(item.duration)
                    if dur.isFinite && dur > 0 {
                        self.durationSeconds = dur
                    }
                }
                self.onProgressChanged?(
                    self.currentMediaKey,
                    self.currentPositionSeconds,
                    self.durationSeconds,
                    self.isPlaying
                )
            }
        }
        installAudioInterruptionObserver()
    }

    deinit {
        displayLink?.invalidate()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    public func play(
        url: URL,
        title: String,
        sourceLabel: String,
        mediaKey: String?,
        resumeSeconds: Double = 0,
        httpHeaders: [String: String] = [:]
    ) {
        stopInternal(clearMetadata: false)
        configureAudioSession()

        currentMediaKey = mediaKey
        currentTitle = title
        currentSourceLabel = sourceLabel
        currentPositionSeconds = max(0, resumeSeconds)
        durationSeconds = 0
        pendingResumeSeconds = max(0, resumeSeconds)

        let options: [String: Any] = httpHeaders.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": httpHeaders]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: pixelAttrs)
        item.add(output)
        self.videoOutput = output

        onStatusMessage?("正在载入 · \(title)...")

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch observed.status {
                case .readyToPlay:
                    let dur = CMTimeGetSeconds(observed.duration)
                    if dur.isFinite && dur > 0 {
                        self.durationSeconds = dur
                    }
                    if self.pendingResumeSeconds > 2.0 {
                        let target = CMTime(seconds: self.pendingResumeSeconds, preferredTimescale: 600)
                        self.pendingResumeSeconds = 0
                        self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                            Task { @MainActor [weak self] in
                                self?.applyPlaybackRateAndPlay()
                            }
                        }
                    } else {
                        self.applyPlaybackRateAndPlay()
                    }
                    self.onStatusMessage?("正在播放 · \(title)")
                case .failed:
                    let err = observed.error?.localizedDescription ?? "无法播放该视频"
                    self.isPlaying = false
                    self.onStatusMessage?("播放失败：\(err)")
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = false
                self.onStatusMessage?("播放结束 · \(title)")
                self.onProgressChanged?(self.currentMediaKey, self.durationSeconds, self.durationSeconds, false)
            }
        }

        player.replaceCurrentItem(with: item)
        // 若存在断点续播进度，等待 readyToPlay 完成精准 seek 后再起播，避免闪出 00:00 片头声音
        if pendingResumeSeconds <= 2.0 {
            applyPlaybackRateAndPlay()
        }
        startDisplayLink()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    public func pause() {
        player.pause()
        isPlaying = false
        onProgressChanged?(currentMediaKey, currentPositionSeconds, durationSeconds, false)
        onStatusMessage?("已暂停 · \(currentTitle)")
    }

    public func resume() {
        guard player.currentItem != nil else { return }
        applyPlaybackRateAndPlay()
        onProgressChanged?(currentMediaKey, currentPositionSeconds, durationSeconds, true)
        onStatusMessage?("正在播放 · \(currentTitle)")
    }

    public func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let clamped = max(0, durationSeconds > 0 ? min(seconds, durationSeconds) : seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentPositionSeconds = clamped
        delayQueue.removeAll(keepingCapacity: false)
        onProgressChanged?(currentMediaKey, clamped, durationSeconds, isPlaying)
    }

    public func skip(by deltaSeconds: Double) {
        seek(to: currentPositionSeconds + deltaSeconds)
    }

    public func setPlaybackRate(_ rate: Float) {
        playbackRate = min(max(rate, 0.5), 2.5)
        if isPlaying {
            player.rate = playbackRate
        }
    }

    public func setVolumePercent(_ percent: Int) {
        player.volume = Float(min(max(percent, 0), 100)) / 100.0
    }

    public func stop() {
        stopInternal(clearMetadata: true)
    }

    // MARK: - Private

    private func applyPlaybackRateAndPlay() {
        player.play()
        player.rate = playbackRate
        isPlaying = true
    }

    private func startDisplayLink() {
        displayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(handleDisplayLinkTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard let output = videoOutput else { return }
        let now = CACurrentMediaTime()
        let targetTimestamp = audioVideoSyncOffsetSeconds < 0
            ? link.timestamp + abs(audioVideoSyncOffsetSeconds)
            : link.timestamp

        let itemTime = output.itemTime(forHostTime: targetTimestamp)
        if itemTime.isValid && output.hasNewPixelBuffer(forItemTime: itemTime) {
            if let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                if audioVideoSyncOffsetSeconds > 0.05 {
                    delayQueue.append(DelayedFrame(deliverAt: now + audioVideoSyncOffsetSeconds, buffer: buffer))
                    if delayQueue.count > 160 {
                        delayQueue.removeFirst(delayQueue.count - 160)
                    }
                } else {
                    delayQueue.removeAll(keepingCapacity: false)
                    onPixelBufferFrame?(buffer)
                }
            }
        }

        if !delayQueue.isEmpty {
            var latestReady: CVPixelBuffer?
            while let first = delayQueue.first, first.deliverAt <= now {
                latestReady = first.buffer
                delayQueue.removeFirst()
            }
            if let latestReady {
                onPixelBufferFrame?(latestReady)
            }
        }
    }

    private func stopInternal(clearMetadata: Bool) {
        displayLink?.invalidate()
        displayLink = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil

        player.pause()
        player.replaceCurrentItem(with: nil)
        videoOutput = nil
        delayQueue.removeAll(keepingCapacity: false)
        isPlaying = false

        if clearMetadata {
            currentMediaKey = nil
            currentTitle = ""
            currentSourceLabel = ""
            currentPositionSeconds = 0
            durationSeconds = 0
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowBluetoothA2DP])
            try session.setActive(true)
        } catch {}
    }

    private func installAudioInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                return
            }
            let optionsValue = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == .ended && shouldResume && self.isPlaying {
                    self.configureAudioSession()
                    self.applyPlaybackRateAndPlay()
                }
            }
        }
    }
}
