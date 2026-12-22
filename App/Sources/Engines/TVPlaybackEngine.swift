import AVFoundation
import CoreVideo
import DashCastCore
import Foundation
import UIKit
import WebKit

/// 电视双引擎播放器：
/// 1. 原生 HLS / M3U 模式：AVPlayer + AVPlayerItemVideoOutput -> CVPixelBuffer（经 Metal 渲染至 CarPlay，防盒子黑屏），
///    内置帧缓冲延迟队列实现精确 -1.0s ~ +5.0s 音画同步微调及断流自动重连。
/// 2. 央视频默认模式：受控 WKWebView + YangshipinWebBridge.js 自动全屏起播与公开 HLS 流探测，
///    开箱即用无需用户提供账号/Token；同时支持帧捕投射至 CarPlay Metal 画布。
@MainActor
public final class TVPlaybackEngine: NSObject {
    public enum ActiveBackend: Equatable {
        case idle
        case nativeAVPlayer
        case yangshipinWeb
    }

    public private(set) var activeBackend: ActiveBackend = .idle
    public private(set) var currentChannel: TVChannel?
    public private(set) var isPlaying: Bool = false

    /// 当用户选择原生图层模式时可直接使用该 AVPlayer
    public let player = AVPlayer()
    /// 央视频 Web 播放容器（可直挂 CarPlay 或离屏帧捕）
    public let webView: WKWebView

    /// 供 CarPlayMetalVideoView & 手机预览画面订阅的帧回调
    public var onPixelBufferFrame: ((CVPixelBuffer) -> Void)?
    public var onSnapshotFrame: ((CGImage) -> Void)?
    public var onStatusUpdate: ((String, Bool) -> Void)?
    public var onBackendChanged: ((ActiveBackend) -> Void)?

    public var audioVideoSyncOffsetSeconds: Double = 0.0
    public var webProjectionMode: WebProjectionMode = .frameCapture {
        didSet { updateWebCaptureTimer() }
    }
    public var frameCaptureFPS: Int = 15 {
        didSet { updateWebCaptureTimer() }
    }
    public var aspectFill: Bool = false {
        didSet {
            webView.evaluateJavaScript("window.__dashcastFocusVideo && window.__dashcastFocusVideo(\(aspectFill ? "true" : "false"));")
        }
    }

    private var videoOutput: AVPlayerItemVideoOutput?
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var statusObservation: NSKeyValueObservation?
    nonisolated(unsafe) private var failObserver: NSObjectProtocol?
    nonisolated(unsafe) private var stallObserver: NSObjectProtocol?
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    nonisolated(unsafe) private var reconnectTask: Task<Void, Never>?
    nonisolated(unsafe) private var webCaptureTimer: Timer?
    private var isCapturingSnapshot = false
    private var isAutoUpgradedFromWeb = false
    private var failedAutoUpgradeChannelIDs: Set<String> = []

    // 音画同步延迟缓冲队列（用于正延迟，将视频帧延后对应毫秒显示以对齐车载蓝牙音频延迟）
    private struct DelayedFrame {
        let deliverAt: CFTimeInterval
        let buffer: CVPixelBuffer
    }
    private var delayQueue: [DelayedFrame] = []

    public override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let contentController = WKUserContentController()
        let autoFlagScript = WKUserScript(
            source: "window.__dashcastAutoFullscreen = true;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        contentController.addUserScript(autoFlagScript)

        if let scriptURL = Bundle.main.url(forResource: "YangshipinWebBridge", withExtension: "js"),
           let scriptBody = try? String(contentsOf: scriptURL, encoding: .utf8) {
            let bridgeScript = WKUserScript(
                source: scriptBody,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false
            )
            contentController.addUserScript(bridgeScript)
        }

        config.userContentController = contentController
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720), configuration: config)
        super.init()

        self.webView.isOpaque = true
        self.webView.backgroundColor = .black
        self.webView.scrollView.backgroundColor = .black
        self.webView.scrollView.isScrollEnabled = false
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
        // 央视频官方 ?pid= 频道页必须使用桌面端 Safari UA 才能在网页内直接拉起播放器，移动端 UA 会被重定向到客户端下载页
        self.webView.customUserAgent = BrowserUserAgentMode.desktop.userAgentString
        config.userContentController.add(WeakScriptMessageHandler(delegate: self), name: "dashcast")

        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        installAudioInterruptionObserver()
    }

    deinit {
        webCaptureTimer?.invalidate()
        displayLink?.invalidate()
        reconnectTask?.cancel()
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    public func play(channel: TVChannel) {
        stopInternal(keepChannel: true)
        currentChannel = channel
        isAutoUpgradedFromWeb = false
        configurePlaybackAudioSession()

        if let streamURL = channel.resolvedStreamURL {
            startNativeStream(url: streamURL, channel: channel, autoUpgraded: false)
        } else if let webURL = channel.resolvedWebURL {
            startYangshipinWeb(url: webURL, channel: channel)
        } else {
            onStatusUpdate?("当前频道缺少可用播放地址", false)
        }
    }

    public func togglePlayPause() {
        guard let channel = currentChannel else { return }
        switch activeBackend {
        case .nativeAVPlayer:
            if isPlaying {
                player.pause()
                isPlaying = false
                onStatusUpdate?("已暂停 · \(channel.name)", false)
            } else {
                player.play()
                isPlaying = true
                onStatusUpdate?("正在播放 · \(channel.name)", true)
            }
        case .yangshipinWeb:
            webView.evaluateJavaScript("window.__dashcastTogglePlayback ? window.__dashcastTogglePlayback() : false;") { [weak self] result, _ in
                Task { @MainActor in
                    guard let self else { return }
                    let playing = (result as? Bool) ?? !self.isPlaying
                    self.isPlaying = playing
                    self.onStatusUpdate?(playing ? "正在播放 · \(channel.name)" : "已暂停 · \(channel.name)", playing)
                }
            }
        case .idle:
            play(channel: channel)
        }
    }

    public func stop() {
        stopInternal(keepChannel: false)
    }

    // MARK: - Native AVPlayer + VideoOutput

    private func startNativeStream(url: URL, channel: TVChannel, autoUpgraded: Bool) {
        activeBackend = .nativeAVPlayer
        isAutoUpgradedFromWeb = autoUpgraded
        onBackendChanged?(.nativeAVPlayer)
        onStatusUpdate?("正在连接直播流 · \(channel.name)...", true)

        var headers: [String: String] = [:]
        if let ua = channel.userAgent, !ua.isEmpty {
            headers["User-Agent"] = ua
        }
        if let ref = channel.referer, !ref.isEmpty {
            headers["Referer"] = ref
        }

        let assetOptions: [String: Any] = headers.isEmpty
            ? [:]
            : ["AVURLAssetHTTPHeaderFieldsKey": headers]

        let asset = AVURLAsset(url: url, options: assetOptions)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 2.0

        let pixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: pixelAttributes)
        item.add(output)
        self.videoOutput = output

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isPlaying = true
                    self.onStatusUpdate?("正在播放 · \(channel.name)", true)
                case .failed:
                    if self.isAutoUpgradedFromWeb, let fallbackChannel = self.currentChannel, let webURL = fallbackChannel.resolvedWebURL {
                        // 央视频探测流若受防盗链/Cookie限制失败，立即自动回退到央视频网页播放，绝不死循环黑屏
                        self.failedAutoUpgradeChannelIDs.insert(fallbackChannel.id)
                        self.stopInternal(keepChannel: true)
                        self.startYangshipinWeb(url: webURL, channel: fallbackChannel)
                    } else {
                        let msg = observedItem.error?.localizedDescription ?? "流加载失败"
                        self.isPlaying = false
                        self.onStatusUpdate?("连接中断，正在重连（\(msg)）", false)
                        self.scheduleReconnect(channel: channel)
                    }
                default:
                    break
                }
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleReconnect(channel: channel)
            }
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.player.play()
            }
        }

        player.replaceCurrentItem(with: item)
        player.play()
        isPlaying = true

        startDisplayLink()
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
        // 负延迟时提前读取 itemTime；正延迟时推入延迟帧队列按目标时间渲染
        let targetTimestamp = audioVideoSyncOffsetSeconds < 0
            ? link.timestamp + abs(audioVideoSyncOffsetSeconds)
            : link.timestamp

        let itemTime = output.itemTime(forHostTime: targetTimestamp)
        if itemTime.isValid && output.hasNewPixelBuffer(forItemTime: itemTime) {
            if let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                if audioVideoSyncOffsetSeconds > 0.05 {
                    delayQueue.append(DelayedFrame(deliverAt: now + audioVideoSyncOffsetSeconds, buffer: buffer))
                    // 防止长时间缓冲占用过高内存（最多保留 5 秒 @ 30fps ≈ 150 帧）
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

    private func scheduleReconnect(channel: TVChannel) {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.currentChannel?.id == channel.id else { return }
            self.play(channel: channel)
        }
    }

    // MARK: - Yangshipin Web Backend

    private func startYangshipinWeb(url: URL, channel: TVChannel) {
        activeBackend = .yangshipinWeb
        onBackendChanged?(.yangshipinWeb)
        isPlaying = true
        onStatusUpdate?("正在打开央视频 · \(channel.name)...", true)

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        webView.load(request)
        updateWebCaptureTimer()
    }

    private func updateWebCaptureTimer() {
        webCaptureTimer?.invalidate()
        webCaptureTimer = nil

        guard activeBackend == .yangshipinWeb, webProjectionMode == .frameCapture else { return }

        let interval = 1.0 / Double(min(max(frameCaptureFPS, 5), 30))
        webCaptureTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.captureWebSnapshot()
            }
        }
    }

    private func captureWebSnapshot() {
        guard !isCapturingSnapshot, activeBackend == .yangshipinWeb else { return }
        isCapturingSnapshot = true

        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = false
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isCapturingSnapshot = false
                if let cgImage = image?.cgImage {
                    self.onSnapshotFrame?(cgImage)
                }
            }
        }
    }

    // MARK: - Cleanup & Audio Session

    private func stopInternal(keepChannel: Bool) {
        reconnectTask?.cancel()
        reconnectTask = nil
        displayLink?.invalidate()
        displayLink = nil
        webCaptureTimer?.invalidate()
        webCaptureTimer = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        failObserver = nil
        stallObserver = nil

        player.pause()
        player.replaceCurrentItem(with: nil)
        videoOutput = nil
        delayQueue.removeAll(keepingCapacity: false)

        if activeBackend == .yangshipinWeb {
            webView.loadHTMLString("<html><body style='background:#000'></body></html>", baseURL: nil)
        }

        isPlaying = false
        activeBackend = .idle
        if !keepChannel {
            currentChannel = nil
            onBackendChanged?(.idle)
        }
    }

    private func configurePlaybackAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            // 保持静默容错
        }
    }

    /// 导航语音播报或电话中断结束后自动恢复电视播放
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
                if type == .ended && shouldResume && self.isPlaying && self.activeBackend == .nativeAVPlayer {
                    self.configurePlaybackAudioSession()
                    self.player.play()
                }
            }
        }
    }
}

// MARK: - WKNavigationDelegate, WKUIDelegate & WKScriptMessageHandler

extension TVPlaybackEngine: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("window.__dashcastFocusVideo && window.__dashcastFocusVideo(\(aspectFill ? "true" : "false"));")
        if let name = currentChannel?.name, activeBackend == .yangshipinWeb {
            onStatusUpdate?("正在播放 · \(name)", true)
        }
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        if type == "detectedHLS",
           !isAutoUpgradedFromWeb,
           let payload = body["payload"] as? [String: Any],
           let urlString = payload["url"] as? String,
           let streamURL = URL(string: urlString),
           let channel = currentChannel,
           !failedAutoUpgradeChannelIDs.contains(channel.id),
           activeBackend == .yangshipinWeb {
            // 页面暴露公开 .m3u8 流时尝试升级为原生 AVPlayer + Metal；若流受防盗链限制则自动回退回央视频网页
            var upgraded = channel
            upgraded.streamURL = urlString
            upgraded.referer = channel.resolvedWebURL?.absoluteString ?? "https://www.yangshipin.cn/"
            upgraded.userAgent = BrowserUserAgentMode.mobile.userAgentString
            stopInternal(keepChannel: true)
            startNativeStream(url: streamURL, channel: upgraded, autoUpgraded: true)
        } else if type == "videoReady", let name = currentChannel?.name {
            onStatusUpdate?("正在播放 · \(name)", true)
        }
    }
}

/// 避免 WKUserContentController 强引用循环的桥接包装器
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
