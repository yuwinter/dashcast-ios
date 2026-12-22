import AVFoundation
import CoreVideo
import DashCastCore
import UIKit
import WebKit

/// 挂载在 CarPlay `CPWindow.rootViewController` 上的全屏渲染画布控制器。
/// 统一协调 4 种显示状态：驻车待机/大时钟屏保、Metal 视频/镜像/帧捕画布、原生 AVPlayerLayer、直挂 WKWebView。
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

        showStandby(
            deviceName: "DashCast",
            subtitle: "选择「电视」「视频」「浏览器」或「手机镜像」开始投屏",
            theme: .auroraClock
        )
    }

    public func updateAspectMode(_ mode: VideoAspectMode) {
        metalView.aspectMode = mode
        playerLayerHost.playerLayer.videoGravity = mode == .aspectFill ? .resizeAspectFill : .resizeAspect
    }

    public func showStandby(deviceName: String, subtitle: String, theme: StandbyTheme = .auroraClock) {
        detachMountedWebView()
        metalView.clear()
        metalView.isHidden = true
        playerLayerHost.playerLayer.player = nil
        playerLayerHost.isHidden = true
        webHostView.isHidden = true
        standbyView.isHidden = false
        standbyView.configure(deviceName: deviceName, subtitle: subtitle, theme: theme)
        standbyView.setClockActive(true)
    }

    public func showMetalCanvas() {
        detachMountedWebView()
        standbyView.setClockActive(false)
        standbyView.isHidden = true
        playerLayerHost.isHidden = true
        webHostView.isHidden = true
        metalView.isHidden = false
    }

    public func showNativePlayer(_ player: AVPlayer, aspectMode: VideoAspectMode) {
        detachMountedWebView()
        standbyView.setClockActive(false)
        standbyView.isHidden = true
        metalView.isHidden = true
        webHostView.isHidden = true
        playerLayerHost.isHidden = false
        playerLayerHost.playerLayer.player = player
        playerLayerHost.playerLayer.videoGravity = aspectMode == .aspectFill ? .resizeAspectFill : .resizeAspect
    }

    public func showDirectWebView(_ webView: WKWebView) {
        standbyView.setClockActive(false)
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

// MARK: - 驻车大时钟 / 极光氛围钟 / 经典车标待机屏保

@MainActor
private final class CarPlayStandbyView: UIView {
    private let auroraLayer = CAGradientLayer()
    private let clockContainer = UIStackView()
    private let timeLabel = UILabel()
    private let secondsLabel = UILabel()
    private let dateLabel = UILabel()
    private let statusPill = UILabel()

    private let classicContainer = UIStackView()
    private let iconRing = UIView()
    private let iconView = UIImageView()
    private let classicTitleLabel = UILabel()
    private let classicSubtitleLabel = UILabel()
    private let classicBadgeLabel = UILabel()

    nonisolated(unsafe) private var clockTimer: Timer?
    private var currentTheme: StandbyTheme = .auroraClock
    private var currentDeviceName: String = "DashCast"
    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private let secFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "ss"
        return f
    }()
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)
        UIDevice.current.isBatteryMonitoringEnabled = true

        setupAuroraBackground()
        setupClockUI()
        setupClassicUI()
        updateClockText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        clockTimer?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        auroraLayer.frame = bounds
    }

    func configure(deviceName: String, subtitle: String, theme: StandbyTheme) {
        currentDeviceName = deviceName
        currentTheme = theme
        classicBadgeLabel.text = "  \(deviceName)  "
        classicSubtitleLabel.text = subtitle

        switch theme {
        case .classicEmblem:
            auroraLayer.isHidden = true
            clockContainer.isHidden = true
            classicContainer.isHidden = false
        case .digitalClock:
            auroraLayer.isHidden = true
            classicContainer.isHidden = true
            clockContainer.isHidden = false
        case .auroraClock:
            auroraLayer.isHidden = false
            classicContainer.isHidden = true
            clockContainer.isHidden = false
        }
        updateClockText()
    }

    func setClockActive(_ active: Bool) {
        clockTimer?.invalidate()
        clockTimer = nil
        guard active else { return }
        updateClockText()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateClockText()
            }
        }
    }

    private func setupAuroraBackground() {
        auroraLayer.type = .radial
        auroraLayer.colors = [
            UIColor(red: 0.06, green: 0.42, blue: 0.34, alpha: 0.55).cgColor,
            UIColor(red: 0.04, green: 0.14, blue: 0.24, alpha: 0.75).cgColor,
            UIColor(red: 0.02, green: 0.04, blue: 0.07, alpha: 1.0).cgColor
        ]
        auroraLayer.locations = [0.0, 0.5, 1.0]
        auroraLayer.startPoint = CGPoint(x: 0.5, y: 0.35)
        auroraLayer.endPoint = CGPoint(x: 1.05, y: 1.1)
        layer.addSublayer(auroraLayer)

        let anim = CABasicAnimation(keyPath: "startPoint")
        anim.fromValue = CGPoint(x: 0.35, y: 0.25)
        anim.toValue = CGPoint(x: 0.65, y: 0.45)
        anim.duration = 7.0
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        auroraLayer.add(anim, forKey: "auroraDrift")
    }

    private func setupClockUI() {
        let emerald = UIColor(red: 0.08, green: 0.87, blue: 0.61, alpha: 1.0)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 104, weight: .bold)
        timeLabel.textColor = .white
        timeLabel.adjustsFontSizeToFitWidth = true
        timeLabel.minimumScaleFactor = 0.5

        secondsLabel.font = .monospacedDigitSystemFont(ofSize: 32, weight: .semibold)
        secondsLabel.textColor = emerald

        let timeRow = UIStackView(arrangedSubviews: [timeLabel, secondsLabel])
        timeRow.axis = .horizontal
        timeRow.alignment = .lastBaseline
        timeRow.spacing = 10

        dateLabel.font = .systemFont(ofSize: 22, weight: .medium)
        dateLabel.textColor = UIColor(white: 0.82, alpha: 1.0)
        dateLabel.textAlignment = .center

        statusPill.font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
        statusPill.textColor = emerald
        statusPill.backgroundColor = emerald.withAlphaComponent(0.14)
        statusPill.layer.borderColor = emerald.withAlphaComponent(0.45).cgColor
        statusPill.layer.borderWidth = 1
        statusPill.layer.cornerRadius = 15
        statusPill.layer.masksToBounds = true
        statusPill.textAlignment = .center

        clockContainer.axis = .vertical
        clockContainer.alignment = .center
        clockContainer.spacing = 10
        clockContainer.translatesAutoresizingMaskIntoConstraints = false
        clockContainer.addArrangedSubview(timeRow)
        clockContainer.addArrangedSubview(dateLabel)
        clockContainer.addArrangedSubview(statusPill)
        addSubview(clockContainer)

        NSLayoutConstraint.activate([
            statusPill.heightAnchor.constraint(equalToConstant: 30),
            statusPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 210),
            clockContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            clockContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            clockContainer.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            clockContainer.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24)
        ])
    }

    private func setupClassicUI() {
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

        classicTitleLabel.text = "DashCast 已就绪"
        classicTitleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        classicTitleLabel.textColor = .white
        classicTitleLabel.textAlignment = .center

        classicSubtitleLabel.font = .systemFont(ofSize: 15, weight: .regular)
        classicSubtitleLabel.textColor = UIColor(white: 0.72, alpha: 1.0)
        classicSubtitleLabel.textAlignment = .center
        classicSubtitleLabel.numberOfLines = 2

        classicBadgeLabel.font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
        classicBadgeLabel.textColor = emerald
        classicBadgeLabel.backgroundColor = emerald.withAlphaComponent(0.12)
        classicBadgeLabel.layer.borderColor = emerald.withAlphaComponent(0.45).cgColor
        classicBadgeLabel.layer.borderWidth = 1
        classicBadgeLabel.layer.cornerRadius = 14
        classicBadgeLabel.layer.masksToBounds = true
        classicBadgeLabel.textAlignment = .center

        classicContainer.axis = .vertical
        classicContainer.alignment = .center
        classicContainer.spacing = 12
        classicContainer.translatesAutoresizingMaskIntoConstraints = false
        classicContainer.addArrangedSubview(iconRing)
        classicContainer.addArrangedSubview(classicTitleLabel)
        classicContainer.addArrangedSubview(classicSubtitleLabel)
        classicContainer.addArrangedSubview(classicBadgeLabel)
        addSubview(classicContainer)

        NSLayoutConstraint.activate([
            iconRing.widthAnchor.constraint(equalToConstant: 80),
            iconRing.heightAnchor.constraint(equalToConstant: 80),
            iconView.centerXAnchor.constraint(equalTo: iconRing.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconRing.centerYAnchor),
            classicBadgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            classicBadgeLabel.heightAnchor.constraint(equalToConstant: 30),
            classicContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            classicContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            classicContainer.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
            classicContainer.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32)
        ])
    }

    private func updateClockText() {
        let now = Date()
        timeLabel.text = timeFormatter.string(from: now)
        secondsLabel.text = secFormatter.string(from: now)
        dateLabel.text = dateFormatter.string(from: now)

        let level = UIDevice.current.batteryLevel
        let batteryText: String
        if level >= 0 {
            let pct = Int((level * 100).rounded())
            let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
            batteryText = charging ? "⚡ \(pct)%" : "电量 \(pct)%"
        } else {
            batteryText = "驻车屏保"
        }
        statusPill.text = "   \(currentDeviceName) · \(batteryText)   "
    }
}
