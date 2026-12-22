import CarPlay
import DashCastCore
import SwiftUI
import UIKit

/// 标准 UIApplicationDelegate 入口，确保手机端 UIWindowScene 与 CarPlay CPTemplateApplicationScene
/// 在多场景生命周期下完全隔离、互不干扰。
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        _ = AppModel.shared
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if connectingSceneSession.role == .carTemplateApplication {
            let config = UISceneConfiguration(
                name: "DashCastCarPlayScene",
                sessionRole: connectingSceneSession.role
            )
            config.delegateClass = CarPlaySceneDelegate.self
            return config
        }

        let config = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        config.delegateClass = PhoneSceneDelegate.self
        return config
    }
}

/// 手机端主窗口 SceneDelegate
@MainActor
final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        window.overrideUserInterfaceStyle = .dark
        window.backgroundColor = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)

        let rootController = PhoneRootContainerViewController()
        window.rootViewController = rootController
        self.window = window
        window.makeKeyAndVisible()
    }
}

/// 包装 SwiftUI 根视图，同时在窗口可见边界底层（不透明遮罩下方）放置 1280×720 离屏 WebView 宿主容器。
/// 置于窗口内而非屏幕外 (-2000,-2000) 可避免 iOS WebKit 将其判定为视口外遮挡而暂停视频解码与 takeSnapshot 帧渲染。
@MainActor
private final class PhoneRootContainerViewController: UIViewController {
    private let offscreenWebHost = UIView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720))
    private let opaqueShieldView = UIView()

    override func viewDidLoad() {
        super.viewDidLoad()
        let bgColor = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)
        view.backgroundColor = bgColor

        offscreenWebHost.isUserInteractionEnabled = false
        offscreenWebHost.clipsToBounds = true
        // 保持内部 1280×720 桌面宽屏布局，整体缩放到窗口内左上方底层
        offscreenWebHost.layer.anchorPoint = .zero
        offscreenWebHost.frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        offscreenWebHost.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
        view.addSubview(offscreenWebHost)

        // 不透明底层背景遮挡住缩微 WebView，用户完全不可见，但 WebKit 仍保持全速渲染
        opaqueShieldView.backgroundColor = bgColor
        opaqueShieldView.isUserInteractionEnabled = false
        opaqueShieldView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(opaqueShieldView)
        NSLayoutConstraint.activate([
            opaqueShieldView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            opaqueShieldView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            opaqueShieldView.topAnchor.constraint(equalTo: view.topAnchor),
            opaqueShieldView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        AppModel.shared.registerHiddenWebContainer(offscreenWebHost)

        let hosting = UIHostingController(rootView: RootContentView(model: AppModel.shared))
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(hosting)
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hosting.didMove(toParent: self)
    }
}

/// 手机端主页面布局（高度还原三张参考图）
struct RootContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            DashCastTheme.backgroundGradient
                .ignoresSafeArea()

            VStack(spacing: 0) {
                TopBarView(
                    onOpenSettings: { model.showSettingsSheet = true }
                )
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 14)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        CarPlayStatusCard(
                            isConnected: model.sessionState.isCarPlayConnected,
                            screenSizeDescription: model.sessionState.carPlayScreenSizeDescription,
                            deviceName: model.settings.deviceName,
                            projectionMode: model.sessionState.projectionMode,
                            onPreviewTap: { model.showCarPlayPreviewSheet = true }
                        )

                        activeTabContent
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 112)
                }
            }

            FloatingTabBar(
                selectedTab: Binding(
                    get: { model.sessionState.activeTab },
                    set: { model.selectTab($0) }
                )
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showSettingsSheet) {
            SettingsView(model: model)
        }
        .sheet(isPresented: $model.showCarPlayPreviewSheet) {
            CarPlayPreviewSheet(model: model)
        }
        .sheet(isPresented: $model.showBrowserRemoteSheet) {
            BrowserRemoteSheet(model: model)
        }
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch model.sessionState.activeTab {
        case .tv:
            TVTabView(model: model)
        case .video:
            VideoTabView(model: model)
        case .browser:
            BrowserTabView(model: model)
        case .mirror:
            MirrorTabView(model: model)
        case .photos:
            // 预留扩展位占位
            EmptyView()
        }
    }
}
