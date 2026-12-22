import AVFoundation
import CoreVideo
import DashCastCore
import UIKit
import WebKit

/// 挂载在 CarPlay `CPWindow.rootViewController` 上的全屏渲染画布控制器。
/// 统一协调 4 种显示状态：待机欢迎界面、Metal 视频/镜像/帧捕画布、原生 AVPlayerLayer、直挂 WKWebView。
@MainActor
public final class CarPlayCanvasViewController: UIViewController {
    private let metalView = CarPlayMetalVideoView(frame: .zero)
    private let playerLayerHost = PlayerLayerHostView()
    private let webHostView = UIView()
    private let standbyView = CarPlayStandbyView()

    private weak var mountedWebView: WKWebView?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)

        for subview in [metalView, playerLayerHost, webHostView, standbyView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                subview.topAnchor.constraint(equalTo: view.topAnchor),
                subview.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
        }

        showStandby(deviceName: "DashCast", subtitle: "在手机端选择「电视」「浏览器」或「手机镜像」开始投屏")
    }

    public func updateAspectMode(_ mode: VideoAspectMode) {
        metalView.aspectMode = mode
        playerLayerHost.playerLayer.videoGravity = mode == .aspectFill ? .resizeAspectFill : .resizeAspect
    }

    public func showStandby(deviceName: String, subtitle: String) {
        detachMountedWebView()
        metalView.clear()
        metalView.isHidden = true
        playerLayerHost.playerLayer.player = nil
        playerLayerHost.isHidden = true
        webHostView.isHidden = true
        standbyView.isHidden = false
        standbyView.configure(deviceName: deviceName, subtitle: subtitle)
    }

    public func showMetalCanvas() {
        detachMountedWebView()
        standbyView.isHidden = true
        playerLayerHost.isHidden = true
        webHostView.isHidden = true
        metalView.isHidden = false
    }

    public func showNativePlayer(_ player: AVPlayer, aspectMode: VideoAspectMode) {
        detachMountedWebView()
        standbyView.isHidden = true
        metalView.isHidden = true
        webHostView.isHidden = true
        playerLayerHost.isHidden = false
        playerLayerHost.playerLayer.player = player
        playerLayerHost.playerLayer.videoGravity = aspectMode == .aspectFill ? .resizeAspectFill : .resizeAspect
    }

    public func showDirectWebView(_ webView: WKWebView) {
        standbyView.isHidden = true
        metalView.isHidden = true
        playerLayerHost.isHidden = true
        webHostView.isHidden = false

        if mountedWebView !== webView {
            detachMountedWebView()
            webView.removeFromSuperview()
            webView.transform = .identity
            webView.translatesAutoresizingMaskIntoConstraints = false
            webHostView.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: webHostView.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: webHostView.trailingAnchor),
                webView.topAnchor.constraint(equalTo: webHostView.topAnchor),
                webView.bottomAnchor.constraint(equalTo: webHostView.bottomAnchor)
            ])
            mountedWebView = webView
        }
    }

    public func renderPixelBuffer(_ buffer: CVPixelBuffer, rotationDegrees: Int = 0) {
        if metalView.isHidden {
            showMetalCanvas()
        }
        metalView.render(pixelBuffer: buffer, rotationDegrees: rotationDegrees)
    }

    public func renderSnapshot(_ cgImage: CGImage) {
        if metalView.isHidden {
            showMetalCanvas()
        }
        metalView.render(cgImage: cgImage, rotationDegrees: 0)
    }

    private func detachMountedWebView() {
        if let web = mountedWebView, web.superview === webHostView {
            web.removeFromSuperview()
        }
        mountedWebView = nil
    }
}

private final class PlayerLayerHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private final class CarPlayStandbyView: UIView {
    private let iconRing = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let badgeLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 1.0)

        let emerald = UIColor(red: 0.08, green: 0.87, blue: 0.61, alpha: 1.0)

        iconRing.backgroundColor = emerald.withAlphaComponent(0.12)
        iconRing.layer.borderColor = emerald.withAlphaComponent(0.7).cgColor
        iconRing.layer.borderWidth = 2
        iconRing.layer.cornerRadius = 40
        iconRing.translatesAutoresizingMaskIntoConstraints = false

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        iconView.image = UIImage(systemName: "car.fill", withConfiguration: symbolConfig)
        iconView.tintColor = emerald
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconRing.addSubview(iconView)

        titleLabel.text = "DashCast 已就绪"
        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center

        subtitleLabel.font = .systemFont(ofSize: 15, weight: .regular)
        subtitleLabel.textColor = UIColor(white: 0.72, alpha: 1.0)
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 2

        badgeLabel.font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
        badgeLabel.textColor = emerald
        badgeLabel.backgroundColor = emerald.withAlphaComponent(0.12)
        badgeLabel.layer.borderColor = emerald.withAlphaComponent(0.45).cgColor
        badgeLabel.layer.borderWidth = 1
        badgeLabel.layer.cornerRadius = 14
        badgeLabel.layer.masksToBounds = true
        badgeLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [iconRing, titleLabel, subtitleLabel, badgeLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            iconRing.widthAnchor.constraint(equalToConstant: 80),
            iconRing.heightAnchor.constraint(equalToConstant: 80),
            iconView.centerXAnchor.constraint(equalTo: iconRing.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconRing.centerYAnchor),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            badgeLabel.heightAnchor.constraint(equalToConstant: 30),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(deviceName: String, subtitle: String) {
        badgeLabel.text = "  \(deviceName)  "
        subtitleLabel.text = subtitle
    }
}
