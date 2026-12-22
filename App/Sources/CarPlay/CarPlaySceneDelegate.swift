import CarPlay
import DashCastCore
import UIKit

/// CarPlay 场景委托：使用 CPMapTemplate 获取标准 CarPlay 全屏 CPWindow，
/// 兼容原厂 CarPlay 与丰田 CarLife 转 CarPlay 无线/有线盒子。
@MainActor
public final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var carWindow: CPWindow?
    private var mapTemplate: CPMapTemplate?
    private var canvasViewController: CarPlayCanvasViewController?

    public func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController,
        to window: CPWindow
    ) {
        self.interfaceController = interfaceController
        self.carWindow = window

        let canvas = CarPlayCanvasViewController()
        self.canvasViewController = canvas
        window.rootViewController = canvas
        window.makeKeyAndVisible()

        let template = CPMapTemplate()
        template.automaticallyHidesNavigationBar = true
        template.hidesButtonsWithNavigationBar = true
        self.mapTemplate = template

        interfaceController.setRootTemplate(template, animated: false, completion: nil)

        let screenBounds = window.screen.bounds
        let scale = window.screen.scale
        let sizeText = "\(Int(screenBounds.width * scale))×\(Int(screenBounds.height * scale))"

        let appModel = AppModel.shared
        appModel.attachCarPlay(
            canvas: canvas,
            screenSizeDescription: sizeText,
            onProjectionChanged: { [weak self] mode in
                self?.rebuildBarButtons(for: mode)
            }
        )
        rebuildBarButtons(for: appModel.sessionState.projectionMode)
    }

    public func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController,
        from window: CPWindow
    ) {
        AppModel.shared.detachCarPlay()
        self.interfaceController = nil
        self.carWindow = nil
        self.mapTemplate = nil
        self.canvasViewController = nil
    }

    private func rebuildBarButtons(for mode: CarPlayProjectionMode) {
        guard let mapTemplate else { return }
        let appModel = AppModel.shared

        switch mode {
        case .standby:
            mapTemplate.leadingNavigationBarButtons = []
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: "看电视") { _ in
                    Task { @MainActor in appModel.playCurrentTVChannel() }
                },
                CPBarButton(title: "浏览器") { _ in
                    Task { @MainActor in appModel.openLastBrowserPageOnCarPlay() }
                }
            ]

        case .tv:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "上一个台") { _ in
                    Task { @MainActor in appModel.previousTVChannel(autoPlay: true) }
                },
                CPBarButton(title: "下一个台") { _ in
                    Task { @MainActor in appModel.nextTVChannel(autoPlay: true) }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: appModel.sessionState.isTVPlaying ? "暂停" : "播放") { _ in
                    Task { @MainActor in appModel.toggleTVPlayPause() }
                },
                CPBarButton(title: "填充") { _ in
                    Task { @MainActor in appModel.toggleAspectMode() }
                },
                CPBarButton(title: "待机") { _ in
                    Task { @MainActor in appModel.returnToStandby() }
                }
            ]

        case .browser:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "返回") { _ in
                    Task { @MainActor in appModel.browserEngine.goBack() }
                },
                CPBarButton(title: "刷新") { _ in
                    Task { @MainActor in appModel.browserEngine.reload() }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: "全屏视频") { _ in
                    Task { @MainActor in appModel.focusBrowserVideoFullscreen() }
                },
                CPBarButton(title: "待机") { _ in
                    Task { @MainActor in appModel.returnToStandby() }
                }
            ]

        case .mirror:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "适应/铺满") { _ in
                    Task { @MainActor in appModel.toggleAspectMode() }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: "退出镜像") { _ in
                    Task { @MainActor in appModel.returnToStandby() }
                }
            ]
        }
    }
}
