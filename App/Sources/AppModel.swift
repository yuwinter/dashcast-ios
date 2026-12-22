import CoreVideo
import DashCastCore
import Foundation
import Observation
import UIKit
import WebKit

/// DashCast 全局状态与引擎聚合模型，桥接手机 SwiftUI 界面与 CarPlay CPWindow 画布
@MainActor
@Observable
public final class AppModel {
    public static let shared = AppModel()

    public let appGroupIdentifier: String
    public let broadcastExtensionBundleID: String

    public let settingsStore: SettingsStore
    public let channelStore: ChannelCatalogStore
    public let bookmarkStore: BrowserBookmarkStore
    public let coordinator: SessionCoordinator

    public let tvEngine: TVPlaybackEngine
    public let browserEngine: BrowserCastEngine
    public let mirrorReceiver: MirrorReceiverEngine
    public let keepAliveManager: BackgroundKeepAliveManager

    // 可观测视图状态
    public var settings: DashCastSettings
    public var sessionState: DashCastSessionState
    public var tvSourceMode: TVSourceMode
    public var yangshipinChannels: [TVChannel]
    public var m3uChannels: [TVChannel]
    public var m3uSubscriptions: [M3USourceSubscription]
    public var currentTVChannel: TVChannel?
    public var favoriteChannelIDs: Set<String>

    public var browserSites: [BrowserSite]
    public var lastBrowserURLString: String
    public var browserPageTitle: String = "腾讯视频"
    public var browserIsLoading: Bool = false
    public var browserCanGoBack: Bool = false
    public var browserCanGoForward: Bool = false

    public var showSettingsSheet: Bool = false
    public var showCarPlayPreviewSheet: Bool = false
    public var showBrowserRemoteSheet: Bool = false

    public var mirrorListenerStatus: String = "未启动"

    private weak var carPlayCanvas: CarPlayCanvasViewController?
    private weak var previewCanvas: CarPlayCanvasViewController?
    private var onCarPlayProjectionChanged: ((CarPlayProjectionMode) -> Void)?

    /// 离屏隐藏容器，确保帧捕模式下 WKWebView 始终挂载在有效 UIWindow 中从而正常出图
    private weak var hiddenWebContainer: UIView?
    /// 手机端浏览器遥控弹窗的交互宿主（打开弹窗时允许手指直接点网页选视频，同时实时帧捕推给车机）
    private weak var interactiveBrowserHost: UIView?

    private init() {
        let info = Bundle.main.infoDictionary
        let groupID = (info?["DashCastAppGroup"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "group.com.car.dashcast"
        let extBundleID = (info?["DashCastBroadcastExtensionBundleID"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(Bundle.main.bundleIdentifier ?? "com.car.dashcast").BroadcastExtension"

        self.appGroupIdentifier = groupID
        self.broadcastExtensionBundleID = extBundleID

        let sharedDefaults = UserDefaults(suiteName: groupID) ?? .standard
        self.settingsStore = SettingsStore(defaults: sharedDefaults)
        self.channelStore = ChannelCatalogStore(defaults: sharedDefaults)
        self.bookmarkStore = BrowserBookmarkStore(defaults: sharedDefaults)
        self.coordinator = SessionCoordinator()

        self.tvEngine = TVPlaybackEngine()
        self.browserEngine = BrowserCastEngine()
        self.mirrorReceiver = MirrorReceiverEngine(appGroupIdentifier: groupID)
        self.keepAliveManager = BackgroundKeepAliveManager()

        self.settings = settingsStore.settings
        self.sessionState = coordinator.state
        self.tvSourceMode = channelStore.selectedMode
        self.yangshipinChannels = channelStore.yangshipinChannels
        self.m3uChannels = channelStore.m3uChannels
        self.m3uSubscriptions = channelStore.subscriptions
        self.currentTVChannel = channelStore.currentChannel
        self.favoriteChannelIDs = channelStore.favoriteChannelIDs
        self.browserSites = bookmarkStore.allSites
        self.lastBrowserURLString = settingsStore.settings.restoreLastBrowserPage
            ? bookmarkStore.lastURLString
            : "https://v.qq.com"

        applySettingsToEngines()
        wireCallbacks()

        do {
            try mirrorReceiver.startListening()
            self.mirrorListenerStatus = "127.0.0.1:\(mirrorReceiver.activePort)"
        } catch {
            self.mirrorListenerStatus = "启动失败: \(error)"
        }
    }

    // MARK: - Scene Attachment

    public func registerHiddenWebContainer(_ view: UIView) {
        self.hiddenWebContainer = view
        ensureWebViewAttachedForOffscreenCapture(tvEngine.webView)
        ensureWebViewAttachedForOffscreenCapture(browserEngine.webView)
    }

    public func attachCarPlay(
        canvas: CarPlayCanvasViewController,
        screenSizeDescription: String,
        onProjectionChanged: @escaping (CarPlayProjectionMode) -> Void
    ) {
        self.carPlayCanvas = canvas
        self.onCarPlayProjectionChanged = onProjectionChanged
        canvas.updateAspectMode(settings.aspectMode)
        coordinator.setCarPlayConnection(connected: true, screenSizeDescription: screenSizeDescription)
        syncCanvasAppearance(target: canvas)
    }

    public func attachInteractiveBrowserHost(_ view: UIView?) {
        self.interactiveBrowserHost = view
        if let view, settings.webProjectionMode == .frameCapture {
            mountWebView(browserEngine.webView, into: view, fillContainer: true)
        } else {
            ensureWebViewAttachedForOffscreenCapture(browserEngine.webView)
            syncAllCanvases()
        }
    }

    public func detachCarPlay() {
        self.carPlayCanvas = nil
        self.onCarPlayProjectionChanged = nil
        coordinator.setCarPlayConnection(connected: false)
        ensureWebViewAttachedForOffscreenCapture(tvEngine.webView)
        ensureWebViewAttachedForOffscreenCapture(browserEngine.webView)
    }

    public func attachPreviewCanvas(_ canvas: CarPlayCanvasViewController?) {
        self.previewCanvas = canvas
        if let canvas {
            canvas.updateAspectMode(settings.aspectMode)
            syncCanvasAppearance(target: canvas)
        }
    }

    // MARK: - Tab & TV Actions

    public func selectTab(_ tab: DashCastTab) {
        coordinator.selectTab(tab)
    }

    public func selectTVSourceMode(_ mode: TVSourceMode) {
        channelStore.setMode(mode)
        refreshCatalogSnapshots()
    }

    public func selectTVChannel(_ channel: TVChannel, autoPlay: Bool) {
        channelStore.selectChannel(channel)
        refreshCatalogSnapshots()
        if autoPlay {
            playCurrentTVChannel()
        }
    }

    public func playCurrentTVChannel() {
        guard let channel = channelStore.currentChannel else {
            coordinator.updateTVStatus("当前分类暂无频道，请先导入直播源", isPlaying: false)
            return
        }
        browserEngine.stopProjecting()
        keepAliveManager.stop()
        coordinator.startTV(channel: channel)

        if settings.webProjectionMode == .frameCapture {
            ensureWebViewAttachedForOffscreenCapture(tvEngine.webView)
        }
        tvEngine.play(channel: channel)
        syncAllCanvases()
    }

    public func toggleTVPlayPause() {
        if case .tv = sessionState.projectionMode {
            tvEngine.togglePlayPause()
        } else {
            playCurrentTVChannel()
        }
    }

    public func previousTVChannel(autoPlay: Bool = true) {
        guard channelStore.previousChannel() != nil else { return }
        refreshCatalogSnapshots()
        if autoPlay {
            playCurrentTVChannel()
        }
    }

    public func nextTVChannel(autoPlay: Bool = true) {
        guard channelStore.nextChannel() != nil else { return }
        refreshCatalogSnapshots()
        if autoPlay {
            playCurrentTVChannel()
        }
    }

    public func toggleFavoriteChannel(_ channelID: String) {
        channelStore.toggleFavorite(channelID: channelID)
        favoriteChannelIDs = channelStore.favoriteChannelIDs
    }

    public func updateChannel(_ channel: TVChannel) {
        channelStore.updateChannel(channel)
        refreshCatalogSnapshots()
    }

    public func importM3UText(
        _ content: String,
        sourceName: String,
        sourceURL: String? = nil,
        isLocalImport: Bool = false,
        replaceExisting: Bool = true,
        userAgent: String? = nil,
        referer: String? = nil
    ) -> Int {
        let result = channelStore.importM3UContent(
            content,
            sourceName: sourceName,
            sourceURL: sourceURL,
            isLocalImport: isLocalImport,
            replaceExisting: replaceExisting,
            userAgent: userAgent,
            referer: referer
        )
        channelStore.setMode(.m3u)
        refreshCatalogSnapshots()
        return result.channels.count
    }

    public func fetchAndImportM3U(
        from urlString: String,
        name: String,
        userAgent: String? = nil,
        referer: String? = nil
    ) async throws -> Int {
        guard let url = URLNormalizer.normalize(urlString) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        if let ua = userAgent, !ua.isEmpty {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        if let ref = referer, !ref.isEmpty {
            request.setValue(ref, forHTTPHeaderField: "Referer")
        }
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            throw URLError(.cannotDecodeContentData)
        }
        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (url.host ?? "远程 M3U")
            : name
        return importM3UText(
            text,
            sourceName: resolvedName,
            sourceURL: url.absoluteString,
            isLocalImport: false,
            replaceExisting: true,
            userAgent: userAgent,
            referer: referer
        )
    }

    public func clearM3UChannels() {
        channelStore.clearM3UChannels()
        refreshCatalogSnapshots()
    }

    public func removeM3USubscription(id: String) {
        channelStore.removeSubscription(id: id)
        refreshCatalogSnapshots()
    }

    public func resetYangshipinDefaults() {
        channelStore.resetYangshipinDefaults()
        refreshCatalogSnapshots()
    }

    // MARK: - Browser Actions

    public func openBrowserSite(_ site: BrowserSite, presentRemote: Bool = true) {
        tvEngine.stop()
        keepAliveManager.stop()
        bookmarkStore.recordVisit(site.urlString)
        lastBrowserURLString = bookmarkStore.lastURLString
        browserSites = bookmarkStore.allSites

        if settings.webProjectionMode == .frameCapture {
            ensureWebViewAttachedForOffscreenCapture(browserEngine.webView)
        }
        browserEngine.load(site: site)
        browserEngine.isProjectingToCarPlay = true
        coordinator.startBrowser(urlString: site.urlString, title: site.title)
        syncAllCanvases()

        if presentRemote {
            showBrowserRemoteSheet = true
        }
    }

    public func openBrowserURL(_ rawInput: String, presentRemote: Bool = true) {
        guard let normalized = URLNormalizer.normalize(rawInput) else { return }
        tvEngine.stop()
        keepAliveManager.stop()
        bookmarkStore.recordVisit(normalized.absoluteString)
        lastBrowserURLString = bookmarkStore.lastURLString

        if settings.webProjectionMode == .frameCapture {
            ensureWebViewAttachedForOffscreenCapture(browserEngine.webView)
        }
        browserEngine.load(rawInput: normalized.absoluteString)
        browserEngine.isProjectingToCarPlay = true
        let title = URLNormalizer.displayAddress(for: normalized.absoluteString)
        coordinator.startBrowser(urlString: normalized.absoluteString, title: title)
        syncAllCanvases()

        if presentRemote {
            showBrowserRemoteSheet = true
        }
    }

    public func openLastBrowserPageOnCarPlay() {
        openBrowserURL(lastBrowserURLString, presentRemote: false)
    }

    public func addCustomBrowserSite(title: String, rawURL: String) {
        _ = bookmarkStore.addCustomSite(title: title, rawURL: rawURL)
        browserSites = bookmarkStore.allSites
    }

    public func removeCustomBrowserSite(id: String) {
        bookmarkStore.removeCustomSite(id: id)
        browserSites = bookmarkStore.allSites
    }

    public func focusBrowserVideoFullscreen() {
        browserEngine.focusVideoFullscreen(aspectFill: settings.aspectMode == .aspectFill)
    }

    public func clearBrowserCache() {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records) {}
        }
        bookmarkStore.clearHistory()
    }

    // MARK: - Settings & Standby

    public func updateSettings(_ transform: (inout DashCastSettings) -> Void) {
        settingsStore.update(transform)
        settings = settingsStore.settings
        applySettingsToEngines()
        syncAllCanvases()
    }

    public func toggleAspectMode() {
        updateSettings {
            $0.aspectMode = ($0.aspectMode == .aspectFit) ? .aspectFill : .aspectFit
        }
    }

    /// 用户点击「开始镜像」唤起系统 ReplayKit 3-2-1 倒计时前预先开启后台保活，
    /// 防止用户在 3 秒倒计时期间就切去其他 App 导致主进程在连接建立前被系统挂起。
    public func prepareForMirroringLaunch() {
        if settings.keepAliveInBackgroundDuringMirror {
            keepAliveManager.start()
        }
    }

    public func returnToStandby() {
        tvEngine.stop()
        browserEngine.stopProjecting()
        keepAliveManager.stop()
        coordinator.returnToStandby()
        syncAllCanvases()
    }

    // MARK: - Internal Wiring

    private func applySettingsToEngines() {
        tvEngine.audioVideoSyncOffsetSeconds = settings.audioVideoSyncOffsetSeconds
        tvEngine.webProjectionMode = settings.webProjectionMode
        tvEngine.frameCaptureFPS = settings.frameCaptureFPS
        tvEngine.aspectFill = (settings.aspectMode == .aspectFill)

        browserEngine.userAgentMode = settings.defaultUserAgentMode
        browserEngine.projectionMode = settings.webProjectionMode
        browserEngine.captureFPS = settings.frameCaptureFPS

        carPlayCanvas?.updateAspectMode(settings.aspectMode)
        previewCanvas?.updateAspectMode(settings.aspectMode)
    }

    private func wireCallbacks() {
        coordinator.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.sessionState = newState
            // 投屏进行中保持屏幕常亮，避免锁屏冻结离屏 WebView 导致车机画面定格
            UIApplication.shared.isIdleTimerDisabled = (newState.projectionMode != .standby)
            self.onCarPlayProjectionChanged?(newState.projectionMode)
        }

        tvEngine.onStatusUpdate = { [weak self] message, isPlaying in
            self?.coordinator.updateTVStatus(message, isPlaying: isPlaying)
        }

        tvEngine.onBackendChanged = { [weak self] _ in
            self?.syncAllCanvases()
        }

        tvEngine.onPixelBufferFrame = { [weak self] buffer in
            guard let self else { return }
            if self.settings.videoRenderMode == .metalCompatible {
                self.carPlayCanvas?.renderPixelBuffer(buffer, rotationDegrees: 0)
                self.previewCanvas?.renderPixelBuffer(buffer, rotationDegrees: 0)
            }
        }

        tvEngine.onSnapshotFrame = { [weak self] cgImage in
            guard let self else { return }
            self.carPlayCanvas?.renderSnapshot(cgImage)
            self.previewCanvas?.renderSnapshot(cgImage)
        }

        browserEngine.onSnapshotFrame = { [weak self] cgImage in
            guard let self else { return }
            self.carPlayCanvas?.renderSnapshot(cgImage)
            self.previewCanvas?.renderSnapshot(cgImage)
        }

        browserEngine.onNavigationStateChanged = { [weak self] in
            guard let self else { return }
            self.browserPageTitle = self.browserEngine.pageTitle
            self.browserIsLoading = self.browserEngine.isLoading
            self.browserCanGoBack = self.browserEngine.canGoBack
            self.browserCanGoForward = self.browserEngine.canGoForward
            if self.browserEngine.currentURLString != self.lastBrowserURLString {
                self.bookmarkStore.recordVisit(self.browserEngine.currentURLString)
                self.lastBrowserURLString = self.bookmarkStore.lastURLString
            }
        }

        mirrorReceiver.onBroadcastStarted = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.tvEngine.stop()
                self.browserEngine.stopProjecting()
                if self.settings.keepAliveInBackgroundDuringMirror {
                    self.keepAliveManager.start()
                }
                self.coordinator.startMirroring()
                self.syncAllCanvases()
            }
        }

        mirrorReceiver.onBroadcastStopped = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.keepAliveManager.stop()
                self.coordinator.stopMirroring()
                self.syncAllCanvases()
            }
        }

        mirrorReceiver.onTelemetryUpdated = { [weak self] telemetry in
            Task { @MainActor in
                self?.coordinator.updateMirrorTelemetry { $0 = telemetry }
            }
        }

        mirrorReceiver.onDecodedFrame = { [weak self] pixelBuffer, rotation in
            // CVPixelBuffer 跨线程递送给主线程 Metal 画布
            nonisolated(unsafe) let frame = pixelBuffer
            Task { @MainActor in
                guard let self, self.sessionState.projectionMode == .mirror else { return }
                self.carPlayCanvas?.renderPixelBuffer(frame, rotationDegrees: rotation)
                self.previewCanvas?.renderPixelBuffer(frame, rotationDegrees: rotation)
            }
        }
    }

    private func syncAllCanvases() {
        if let carPlayCanvas {
            syncCanvasAppearance(target: carPlayCanvas)
        }
        if let previewCanvas {
            syncCanvasAppearance(target: previewCanvas)
        }
    }

    private func syncCanvasAppearance(target: CarPlayCanvasViewController) {
        target.updateAspectMode(settings.aspectMode)
        switch sessionState.projectionMode {
        case .standby:
            target.showStandby(
                deviceName: settings.deviceName,
                subtitle: "在手机端选择「电视」「浏览器」或「手机镜像」开始投屏"
            )
        case .tv:
            switch tvEngine.activeBackend {
            case .nativeAVPlayer:
                if settings.videoRenderMode == .nativeLayer {
                    target.showNativePlayer(tvEngine.player, aspectMode: settings.aspectMode)
                } else {
                    target.showMetalCanvas()
                }
            case .yangshipinWeb:
                if settings.webProjectionMode == .directWebView, target === carPlayCanvas {
                    target.showDirectWebView(tvEngine.webView)
                } else {
                    ensureWebViewAttachedForOffscreenCapture(tvEngine.webView)
                    target.showMetalCanvas()
                }
            case .idle:
                target.showStandby(deviceName: settings.deviceName, subtitle: "正在准备电视频道...")
            }
        case .browser:
            if settings.webProjectionMode == .directWebView, target === carPlayCanvas {
                target.showDirectWebView(browserEngine.webView)
            } else {
                if let host = interactiveBrowserHost {
                    mountWebView(browserEngine.webView, into: host, fillContainer: true)
                } else {
                    ensureWebViewAttachedForOffscreenCapture(browserEngine.webView)
                }
                target.showMetalCanvas()
            }
        case .mirror:
            target.showMetalCanvas()
        }
    }

    private func ensureWebViewAttachedForOffscreenCapture(_ webView: WKWebView) {
        guard let container = hiddenWebContainer else { return }
        if webView === browserEngine.webView, let interactiveHost = interactiveBrowserHost, settings.webProjectionMode == .frameCapture {
            mountWebView(webView, into: interactiveHost, fillContainer: true)
            return
        }
        mountWebView(webView, into: container, fillContainer: false)
    }

    private func mountWebView(_ webView: WKWebView, into container: UIView, fillContainer: Bool) {
        if webView.superview === container { return }
        webView.removeFromSuperview()
        webView.transform = .identity
        if fillContainer {
            webView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        } else {
            webView.translatesAutoresizingMaskIntoConstraints = true
            webView.frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
            container.addSubview(webView)
        }
    }

    private func refreshCatalogSnapshots() {
        tvSourceMode = channelStore.selectedMode
        yangshipinChannels = channelStore.yangshipinChannels
        m3uChannels = channelStore.m3uChannels
        m3uSubscriptions = channelStore.subscriptions
        currentTVChannel = channelStore.currentChannel
        favoriteChannelIDs = channelStore.favoriteChannelIDs
    }
}
