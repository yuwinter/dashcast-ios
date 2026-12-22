import AVFoundation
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
    public let localMediaStore: LocalMediaStore
    public let webdavStore: WebDAVServerStore
    public let coordinator: SessionCoordinator

    public let tvEngine: TVPlaybackEngine
    public let mediaEngine: MediaPlaybackEngine
    public let browserEngine: BrowserCastEngine
    public let mirrorReceiver: MirrorReceiverEngine
    public let dlnaServer: DLNADMRServer
    public let keepAliveManager: BackgroundKeepAliveManager

    // 全局设置与会话状态
    public var settings: DashCastSettings
    public var sessionState: DashCastSessionState

    // 电视状态
    public var tvSourceMode: TVSourceMode
    public var yangshipinChannels: [TVChannel]
    public var m3uChannels: [TVChannel]
    public var m3uSubscriptions: [M3USourceSubscription]
    public var currentTVChannel: TVChannel?
    public var favoriteChannelIDs: Set<String>
    public var channelProbeResults: [String: ChannelProbeResult] = [:]
    public var isProbingM3U: Bool = false
    public var probeProgressText: String = ""

    // 视频 / WebDAV / DLNA 状态
    public var videoLibraryMode: VideoLibraryMode = .local
    public var localVideos: [LocalVideoItem]
    public var webdavServers: [WebDAVServerConfig]
    public var mediaIsPlaying: Bool = false
    public var mediaTitle: String = ""
    public var mediaSourceLabel: String = ""
    public var mediaStatusMessage: String = ""
    public var mediaPositionSeconds: Double = 0
    public var mediaDurationSeconds: Double = 0
    public var mediaPlaybackRate: Float = 1.0
    public var dlnaIsRunning: Bool = false
    public var dlnaServerAddress: String = "未启动"
    public var dlnaLastReceivedURL: String = ""

    // 浏览器状态
    public var browserSites: [BrowserSite]
    public var lastBrowserURLString: String
    public var browserPageTitle: String = "腾讯视频"
    public var browserIsLoading: Bool = false
    public var browserCanGoBack: Bool = false
    public var browserCanGoForward: Bool = false

    // 弹窗与诊断状态
    public var showSettingsSheet: Bool = false
    public var showCarPlayPreviewSheet: Bool = false
    public var showBrowserRemoteSheet: Bool = false
    public var mirrorListenerStatus: String = "未启动"

    private weak var carPlayCanvas: CarPlayCanvasViewController?
    private weak var previewCanvas: CarPlayCanvasViewController?
    private var onCarPlayProjectionChanged: ((CarPlayProjectionMode) -> Void)?
    private weak var hiddenWebContainer: UIView?
    private weak var interactiveBrowserHost: UIView?
    private var speedTestTask: Task<Void, Never>?
    private var lastSavedProgressTimestamp: CFAbsoluteTime = 0
    private var appLifecycleObservers: [NSObjectProtocol] = []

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
        self.localMediaStore = LocalMediaStore(defaults: sharedDefaults)
        self.webdavStore = WebDAVServerStore(defaults: sharedDefaults)
        self.coordinator = SessionCoordinator()

        self.tvEngine = TVPlaybackEngine()
        self.mediaEngine = MediaPlaybackEngine()
        self.browserEngine = BrowserCastEngine()
        self.mirrorReceiver = MirrorReceiverEngine(appGroupIdentifier: groupID)
        self.dlnaServer = DLNADMRServer(deviceName: settingsStore.settings.deviceName)
        self.keepAliveManager = BackgroundKeepAliveManager()

        self.settings = settingsStore.settings
        self.sessionState = coordinator.state
        self.tvSourceMode = channelStore.selectedMode
        self.yangshipinChannels = channelStore.yangshipinChannels
        self.m3uChannels = channelStore.m3uChannels
        self.m3uSubscriptions = channelStore.subscriptions
        self.currentTVChannel = channelStore.currentChannel
        self.favoriteChannelIDs = channelStore.favoriteChannelIDs
        self.localVideos = localMediaStore.items
        self.webdavServers = webdavStore.servers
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

        if settings.dlnaEnabled {
            startDLNAServer()
        }
        installBackgroundDLNAKeepAliveObservers()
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

    public var visibleM3UChannels: [TVChannel] {
        guard settings.hideDeadM3UChannels else { return m3uChannels }
        return m3uChannels.filter { ch in
            if let probe = channelProbeResults[ch.id] {
                return probe.isReachable
            }
            return true
        }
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
        mediaEngine.stop()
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

    private var excludedDeadM3UIDs: Set<String> {
        guard settings.hideDeadM3UChannels, tvSourceMode == .m3u else { return [] }
        return Set(channelProbeResults.values.filter { !$0.isReachable }.map(\.channelID))
    }

    public func previousTVChannel(autoPlay: Bool = true) {
        guard channelStore.previousChannel(excludingIDs: excludedDeadM3UIDs) != nil else { return }
        refreshCatalogSnapshots()
        if autoPlay {
            playCurrentTVChannel()
        }
    }

    public func nextTVChannel(autoPlay: Bool = true) {
        guard channelStore.nextChannel(excludingIDs: excludedDeadM3UIDs) != nil else { return }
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

    public func startM3USpeedTest() {
        guard !isProbingM3U, !m3uChannels.isEmpty else { return }
        let targets = m3uChannels
        isProbingM3U = true
        channelProbeResults = [:]
        probeProgressText = "测速中 0/\(targets.count)..."

        speedTestTask?.cancel()
        speedTestTask = Task { [weak self] in
            guard let strongSelf = self else { return }
            let results = await ChannelSpeedTester.probeAll(
                channels: targets,
                maxConcurrency: 6,
                timeoutSeconds: 4.0
            ) { result, done, total in
                Task { @MainActor [weak strongSelf] in
                    guard let strongSelf else { return }
                    strongSelf.channelProbeResults[result.channelID] = result
                    strongSelf.probeProgressText = "测速中 \(done)/\(total)..."
                }
            }

            await MainActor.run { [weak strongSelf] in
                guard let strongSelf else { return }
                strongSelf.channelProbeResults = results
                strongSelf.isProbingM3U = false
                let alive = results.values.filter(\.isReachable).count
                let dead = results.count - alive
                strongSelf.probeProgressText = "可用 \(alive) 个 · 失效 \(dead) 个"
            }
        }
    }

    public func cancelM3USpeedTest() {
        speedTestTask?.cancel()
        speedTestTask = nil
        isProbingM3U = false
        probeProgressText = ""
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
        channelProbeResults = [:]
        probeProgressText = ""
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
        channelProbeResults = [:]
        probeProgressText = ""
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

    // MARK: - Local Video, WebDAV & DLNA Actions

    public func importLocalVideo(from sourceURL: URL, suggestedTitle: String? = nil) async throws -> LocalVideoItem {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.isEmpty ? "mp4" : sourceURL.pathExtension
        let id = UUID().uuidString
        let destFileName = "\(id).\(ext)"
        let destURL = LocalMediaStore.mediaDirectoryURL().appendingPathComponent(destFileName)

        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let asset = AVURLAsset(url: destURL)
        let cmDuration = (try? await asset.load(.duration)) ?? .zero
        let durationSeconds = cmDuration.seconds.isFinite ? max(0, cmDuration.seconds) : 0

        let rawTitle = (suggestedTitle?.isEmpty == false)
            ? suggestedTitle!
            : sourceURL.deletingPathExtension().lastPathComponent

        let item = LocalVideoItem(
            id: id,
            title: rawTitle.isEmpty ? "本地视频" : rawTitle,
            fileName: destFileName,
            fileSizeBytes: size,
            durationSeconds: durationSeconds
        )
        localMediaStore.addItem(item)
        localVideos = localMediaStore.items
        return item
    }

    public func removeLocalVideo(id: String) {
        if mediaEngine.currentMediaKey == id {
            mediaEngine.stop()
            coordinator.returnToStandby()
            syncAllCanvases()
        }
        localMediaStore.removeItem(id: id, deleteFile: true)
        localVideos = localMediaStore.items
    }

    public func playLocalVideo(_ item: LocalVideoItem) {
        let fileURL = LocalMediaStore.fileURL(for: item)
        let resume = localMediaStore.resumePosition(for: item.id)
        startMediaPlayback(
            url: fileURL,
            title: item.title,
            sourceLabel: "本地视频",
            mediaKey: item.id,
            resumeSeconds: resume
        )
    }

    public func upsertWebDAVServer(_ config: WebDAVServerConfig) {
        webdavStore.upsert(config)
        webdavServers = webdavStore.servers
    }

    public func removeWebDAVServer(id: String) {
        webdavStore.remove(id: id)
        webdavServers = webdavStore.servers
    }

    public func playWebDAVEntry(_ entry: WebDAVEntry, server: WebDAVServerConfig) {
        var headers: [String: String] = [:]
        if let auth = server.authorizationHeaderValue {
            headers["Authorization"] = auth
        }
        let mediaKey = "webdav|\(entry.url.absoluteString)"
        let resume = localMediaStore.resumePosition(for: mediaKey)
        startMediaPlayback(
            url: entry.url,
            title: entry.name,
            sourceLabel: "WebDAV · \(server.name)",
            mediaKey: mediaKey,
            resumeSeconds: resume,
            httpHeaders: headers
        )
    }

    public func playDLNAStream(urlString: String, title: String?) {
        guard let url = URL(string: urlString) else { return }
        let resolvedTitle = (title?.isEmpty == false) ? title! : (url.lastPathComponent.isEmpty ? "DLNA 投屏视频" : url.lastPathComponent)
        dlnaLastReceivedURL = urlString
        startMediaPlayback(
            url: url,
            title: resolvedTitle,
            sourceLabel: "DLNA 投屏",
            mediaKey: nil,
            resumeSeconds: 0
        )
    }

    private func startMediaPlayback(
        url: URL,
        title: String,
        sourceLabel: String,
        mediaKey: String?,
        resumeSeconds: Double,
        httpHeaders: [String: String] = [:]
    ) {
        tvEngine.stop()
        browserEngine.stopProjecting()
        keepAliveManager.stop()

        mediaTitle = title
        mediaSourceLabel = sourceLabel
        mediaEngine.play(
            url: url,
            title: title,
            sourceLabel: sourceLabel,
            mediaKey: mediaKey,
            resumeSeconds: resumeSeconds,
            httpHeaders: httpHeaders
        )
        coordinator.startMedia(title: title, sourceLabel: sourceLabel)
        syncAllCanvases()
    }

    public func toggleMediaPlayPause() {
        mediaEngine.togglePlayPause()
        mediaIsPlaying = mediaEngine.isPlaying
        onCarPlayProjectionChanged?(sessionState.projectionMode)
    }

    public func setMediaPlaybackRate(_ rate: Float) {
        mediaEngine.setPlaybackRate(rate)
        mediaPlaybackRate = mediaEngine.playbackRate
    }

    public func startDLNAServer() {
        do {
            dlnaServer.updateDeviceName(settings.deviceName)
            let port = try dlnaServer.start()
            dlnaIsRunning = true
            dlnaServerAddress = "\(dlnaServer.advertiseIP):\(port)"
        } catch {
            dlnaIsRunning = false
            dlnaServerAddress = "启动失败"
        }
    }

    public func stopDLNAServer() {
        dlnaServer.stop()
        dlnaIsRunning = false
        dlnaServerAddress = "已关闭"
    }

    // MARK: - Browser Actions

    public func openBrowserSite(_ site: BrowserSite, presentRemote: Bool = true) {
        tvEngine.stop()
        mediaEngine.stop()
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
        mediaEngine.stop()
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

    // MARK: - Settings, Standby & Mirror Launch

    public func updateSettings(_ transform: (inout DashCastSettings) -> Void) {
        let previousDLNA = settings.dlnaEnabled
        let previousName = settings.deviceName
        settingsStore.update(transform)
        settings = settingsStore.settings
        applySettingsToEngines()

        if settings.deviceName != previousName {
            dlnaServer.updateDeviceName(settings.deviceName)
        }
        if settings.dlnaEnabled != previousDLNA {
            if settings.dlnaEnabled { startDLNAServer() } else { stopDLNAServer() }
        }
        syncAllCanvases()
    }

    public func toggleAspectMode() {
        updateSettings {
            $0.aspectMode = ($0.aspectMode == .aspectFit) ? .aspectFill : .aspectFit
        }
    }

    public func cycleStandbyTheme() {
        let all = StandbyTheme.allCases
        let currentIdx = all.firstIndex(of: settings.standbyTheme) ?? 0
        let next = all[(currentIdx + 1) % all.count]
        updateSettings { $0.standbyTheme = next }
    }

    public func prepareForMirroringLaunch() {
        if settings.keepAliveInBackgroundDuringMirror {
            keepAliveManager.start()
        }
    }

    public func returnToStandby() {
        tvEngine.stop()
        mediaEngine.stop()
        browserEngine.stopProjecting()
        keepAliveManager.stop()
        mediaIsPlaying = false
        dlnaServer.updateSnapshot { $0.transportState = "STOPPED" }
        coordinator.returnToStandby()
        syncAllCanvases()
    }

    // MARK: - Internal Wiring

    private func applySettingsToEngines() {
        tvEngine.audioVideoSyncOffsetSeconds = settings.audioVideoSyncOffsetSeconds
        tvEngine.webProjectionMode = settings.webProjectionMode
        tvEngine.frameCaptureFPS = settings.frameCaptureFPS
        tvEngine.aspectFill = (settings.aspectMode == .aspectFill)

        mediaEngine.audioVideoSyncOffsetSeconds = settings.audioVideoSyncOffsetSeconds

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

        mediaEngine.onPixelBufferFrame = { [weak self] buffer in
            guard let self else { return }
            if self.settings.videoRenderMode == .metalCompatible {
                self.carPlayCanvas?.renderPixelBuffer(buffer, rotationDegrees: 0)
                self.previewCanvas?.renderPixelBuffer(buffer, rotationDegrees: 0)
            }
        }

        mediaEngine.onStatusMessage = { [weak self] msg in
            self?.mediaStatusMessage = msg
        }

        mediaEngine.onProgressChanged = { [weak self] mediaKey, position, duration, playing in
            guard let self else { return }
            let playingChanged = (self.mediaIsPlaying != playing)
            self.mediaPositionSeconds = position
            self.mediaDurationSeconds = duration
            self.mediaIsPlaying = playing
            if playingChanged {
                self.onCarPlayProjectionChanged?(self.sessionState.projectionMode)
            }

            // 同步进度回 DLNA 服务端，确保推送端 App 进度条准确
            self.dlnaServer.updateSnapshot {
                $0.positionSeconds = position
                $0.durationSeconds = duration
                $0.transportState = playing ? "PLAYING" : "PAUSED_PLAYBACK"
            }

            // 每 2 秒自动落盘断点续播进度
            if let mediaKey, duration > 5 {
                let now = CFAbsoluteTimeGetCurrent()
                if now - self.lastSavedProgressTimestamp >= 2.0 || !playing {
                    self.lastSavedProgressTimestamp = now
                    self.localMediaStore.saveProgress(mediaKey: mediaKey, positionSeconds: position, durationSeconds: duration)
                    self.localMediaStore.updateDuration(itemID: mediaKey, durationSeconds: duration)
                }
            }
        }

        dlnaServer.onCommand = { [weak self] command in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch command {
                case .loadURI(let urlString, let title):
                    self.playDLNAStream(urlString: urlString, title: title)
                case .play:
                    self.mediaEngine.resume()
                    self.mediaIsPlaying = self.mediaEngine.isPlaying
                    self.onCarPlayProjectionChanged?(self.sessionState.projectionMode)
                case .pause:
                    self.mediaEngine.pause()
                    self.mediaIsPlaying = false
                    self.onCarPlayProjectionChanged?(self.sessionState.projectionMode)
                case .stop:
                    self.returnToStandby()
                case .seek(let seconds):
                    self.mediaEngine.seek(to: seconds)
                case .setVolume(let percent):
                    self.mediaEngine.setVolumePercent(percent)
                }
            }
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
                self.mediaEngine.stop()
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
                subtitle: "在手机端或车机顶栏选择「电视」「视频」「浏览器」「镜像」",
                theme: settings.standbyTheme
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
                target.showStandby(deviceName: settings.deviceName, subtitle: "正在准备电视频道...", theme: settings.standbyTheme)
            }
        case .media:
            if settings.videoRenderMode == .nativeLayer {
                target.showNativePlayer(mediaEngine.player, aspectMode: settings.aspectMode)
            } else {
                target.showMetalCanvas()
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

    /// 当用户开启了 DLNA 接收端并切去同一手机上的 B站/爱奇艺/网盘选片投屏时，
    /// 自动维持轻量级 .mixWithOthers 静音后台会话（不打断第三方 App 声音），防止系统挂起 DLNA 端口导致搜不到设备。
    private func installBackgroundDLNAKeepAliveObservers() {
        let bgObs = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let hasActiveAudio = self.sessionState.isTVPlaying || self.mediaIsPlaying
                if self.settings.dlnaEnabled && self.dlnaIsRunning && !hasActiveAudio {
                    self.keepAliveManager.start()
                }
            }
        }
        let fgObs = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.sessionState.projectionMode != .mirror {
                    self.keepAliveManager.stop()
                }
            }
        }
        appLifecycleObservers = [bgObs, fgObs]
    }
}
