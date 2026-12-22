import DashCastCore
import Foundation
import UIKit
import WebKit

/// 浏览器投屏引擎：
/// - 支持任意网址、常用站点及内置离线 game2048.html
/// - 支持「网页直挂 CarPlay」与「兼容帧捕投屏（适配丰田 CarLife 转 CarPlay 盒子）」双模式
/// - 内置手机端虚拟遥控指令（后退/前进/刷新/滚屏/中心点击/视频铺满全屏/2048 方向键）
@MainActor
public final class BrowserCastEngine: NSObject {
    public let webView: WKWebView

    public private(set) var currentURLString: String = "https://v.qq.com"
    public private(set) var pageTitle: String = "腾讯视频"
    public private(set) var isLoading: Bool = false
    public private(set) var canGoBack: Bool = false
    public private(set) var canGoForward: Bool = false

    public var userAgentMode: BrowserUserAgentMode = .mobile {
        didSet {
            webView.customUserAgent = userAgentMode.userAgentString
        }
    }

    public var projectionMode: WebProjectionMode = .frameCapture {
        didSet { updateCaptureTimer() }
    }

    public var captureFPS: Int = 15 {
        didSet { updateCaptureTimer() }
    }

    public var isProjectingToCarPlay: Bool = false {
        didSet { updateCaptureTimer() }
    }

    public var onSnapshotFrame: ((CGImage) -> Void)?
    public var onNavigationStateChanged: (() -> Void)?

    nonisolated(unsafe) private var captureTimer: Timer?
    private var isCapturing = false

    public override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let contentController = WKUserContentController()
        let flagScript = WKUserScript(
            source: "window.__dashcastAutoFullscreen = false;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        contentController.addUserScript(flagScript)

        if let scriptURL = Bundle.main.url(forResource: "YangshipinWebBridge", withExtension: "js"),
           let scriptBody = try? String(contentsOf: scriptURL, encoding: .utf8) {
            contentController.addUserScript(
                WKUserScript(source: scriptBody, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
            )
        }
        config.userContentController = contentController

        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720), configuration: config)
        super.init()

        webView.backgroundColor = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.customUserAgent = userAgentMode.userAgentString
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    deinit {
        captureTimer?.invalidate()
    }

    public func load(site: BrowserSite) {
        pageTitle = site.title
        if let resource = site.bundledResourceName,
           let fileURL = Bundle.main.url(forResource: resource, withExtension: "html") {
            currentURLString = site.urlString
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
            onNavigationStateChanged?()
            return
        }
        load(rawInput: site.urlString)
    }

    public func load(rawInput: String) {
        guard let url = URLNormalizer.normalize(rawInput) else { return }
        if url.absoluteString == URLNormalizer.offline2048Scheme,
           let fileURL = Bundle.main.url(forResource: "game2048", withExtension: "html") {
            currentURLString = URLNormalizer.offline2048Scheme
            pageTitle = "2048"
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
            onNavigationStateChanged?()
            return
        }

        currentURLString = url.absoluteString
        webView.load(URLRequest(url: url))
        onNavigationStateChanged?()
    }

    public func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    public func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    public func reload() {
        webView.reload()
    }

    public func focusVideoFullscreen(aspectFill: Bool) {
        webView.evaluateJavaScript("window.__dashcastFocusVideo && window.__dashcastFocusVideo(\(aspectFill ? "true" : "false"));")
    }

    public func scroll(dx: CGFloat, dy: CGFloat) {
        webView.evaluateJavaScript("window.__dashcastScroll && window.__dashcastScroll(\(Int(dx)), \(Int(dy)));")
    }

    public func clickCenter() {
        webView.evaluateJavaScript("window.__dashcastClickCenter && window.__dashcastClickCenter();")
    }

    public func send2048Move(_ direction: String) {
        webView.evaluateJavaScript("window.dashcastGameMove && window.dashcastGameMove('\(direction)');")
    }

    public func stopProjecting() {
        isProjectingToCarPlay = false
        captureTimer?.invalidate()
        captureTimer = nil
    }

    private func updateCaptureTimer() {
        captureTimer?.invalidate()
        captureTimer = nil

        guard isProjectingToCarPlay, projectionMode == .frameCapture else { return }
        let interval = 1.0 / Double(min(max(captureFPS, 5), 30))
        captureTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.captureSnapshotFrame()
            }
        }
    }

    private func captureSnapshotFrame() {
        guard !isCapturing, isProjectingToCarPlay else { return }
        isCapturing = true

        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = false
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isCapturing = false
                if let cgImage = image?.cgImage {
                    self.onSnapshotFrame?(cgImage)
                }
            }
        }
    }
}

extension BrowserCastEngine: WKNavigationDelegate, WKUIDelegate {
    /// 拦截视频网站（B站/腾讯/爱奇艺/央视频）常用的 target="_blank" 新窗口链接，改为当前页打开，避免点击视频封面无反应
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

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        syncNavMetadata()
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        syncNavMetadata()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        syncNavMetadata()
    }

    private func syncNavMetadata() {
        if let url = webView.url, url.scheme != "file" {
            currentURLString = url.absoluteString
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        onNavigationStateChanged?()
    }
}
