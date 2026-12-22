import CarPlay
import DashCastCore
import UIKit

/// CarPlay 场景委托：使用 CPMapTemplate 获取标准 CarPlay 全屏 CPWindow，
/// 并支持通过原生 CPListTemplate 在车机大屏直接选频道、选本地视频与常用站点。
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

    // MARK: - 车机顶栏快捷按键（严格控制左右各 <= 2 枚按钮，兼容所有 CarPlay 车机与盒子）

    private func rebuildBarButtons(for mode: CarPlayProjectionMode) {
        guard let mapTemplate else { return }
        let appModel = AppModel.shared

        switch mode {
        case .standby:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "选频道") { [weak self] _ in
                    Task { @MainActor in self?.presentTVChannelList() }
                },
                CPBarButton(title: "选视频") { [weak self] _ in
                    Task { @MainActor in self?.presentLocalVideoList() }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: "站点") { [weak self] _ in
                    Task { @MainActor in self?.presentBrowserSiteList() }
                },
                CPBarButton(title: "切屏保") { _ in
                    Task { @MainActor in appModel.cycleStandbyTheme() }
                }
            ]

        case .tv:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "选台") { [weak self] _ in
                    Task { @MainActor in self?.presentTVChannelList() }
                },
                CPBarButton(title: "下一台") { _ in
                    Task { @MainActor in appModel.nextTVChannel(autoPlay: true) }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: appModel.sessionState.isTVPlaying ? "暂停" : "播放") { _ in
                    Task { @MainActor in appModel.toggleTVPlayPause() }
                },
                CPBarButton(title: "待机") { _ in
                    Task { @MainActor in appModel.returnToStandby() }
                }
            ]

        case .media:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "快退15s") { _ in
                    Task { @MainActor in appModel.mediaEngine.skip(by: -15) }
                },
                CPBarButton(title: "快进15s") { _ in
                    Task { @MainActor in appModel.mediaEngine.skip(by: 15) }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: appModel.mediaIsPlaying ? "暂停" : "播放") { _ in
                    Task { @MainActor in appModel.toggleMediaPlayPause() }
                },
                CPBarButton(title: "待机") { _ in
                    Task { @MainActor in appModel.returnToStandby() }
                }
            ]

        case .browser:
            mapTemplate.leadingNavigationBarButtons = [
                CPBarButton(title: "站点") { [weak self] _ in
                    Task { @MainActor in self?.presentBrowserSiteList() }
                },
                CPBarButton(title: "返回") { _ in
                    Task { @MainActor in appModel.browserEngine.goBack() }
                }
            ]
            mapTemplate.trailingNavigationBarButtons = [
                CPBarButton(title: "全屏") { _ in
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

    // MARK: - CarPlay 原生列表弹窗（无需低头掏手机，车机直接触控/旋钮点选）

    private func presentTVChannelList() {
        guard let interfaceController else { return }
        let appModel = AppModel.shared
        var sections: [CPListSection] = []

        // 1. 收藏频道置顶
        let allChannels = appModel.yangshipinChannels + appModel.visibleM3UChannels
        let favChannels = allChannels.filter { appModel.favoriteChannelIDs.contains($0.id) }
        if !favChannels.isEmpty {
            let items = favChannels.prefix(24).map { ch -> CPListItem in
                let item = CPListItem(text: ch.name, detailText: "收藏 · \(ch.group)")
                item.handler = { [weak self] _, completion in
                    Task { @MainActor in
                        appModel.selectTVChannel(ch, autoPlay: true)
                        self?.interfaceController?.popToRootTemplate(animated: true, completion: nil)
                    }
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "我的收藏", sectionIndexTitle: "藏"))
        }

        // 2. 央视频
        let yspItems = appModel.yangshipinChannels.prefix(30).map { ch -> CPListItem in
            let item = CPListItem(text: ch.name, detailText: ch.group)
            item.handler = { [weak self] _, completion in
                Task { @MainActor in
                    appModel.selectTVChannel(ch, autoPlay: true)
                    self?.interfaceController?.popToRootTemplate(animated: true, completion: nil)
                }
                completion()
            }
            return item
        }
        if !yspItems.isEmpty {
            sections.append(CPListSection(items: yspItems, header: "央视频", sectionIndexTitle: "央"))
        }

        // 3. M3U 直播源（已自动尊重「隐藏失效频道」开关）
        let m3uItems = appModel.visibleM3UChannels.prefix(40).map { ch -> CPListItem in
            let probe = appModel.channelProbeResults[ch.id]
            let detail = probe != nil ? "\(ch.group) · \(probe!.badgeText)" : ch.group
            let item = CPListItem(text: ch.name, detailText: detail)
            item.handler = { [weak self] _, completion in
                Task { @MainActor in
                    appModel.selectTVChannel(ch, autoPlay: true)
                    self?.interfaceController?.popToRootTemplate(animated: true, completion: nil)
                }
                completion()
            }
            return item
        }
        if !m3uItems.isEmpty {
            sections.append(CPListSection(items: m3uItems, header: "直播源（M3U）", sectionIndexTitle: "源"))
        }

        let list = CPListTemplate(title: "选择电视频道", sections: sections)
        interfaceController.pushTemplate(list, animated: true, completion: nil)
    }

    private func presentLocalVideoList() {
        guard let interfaceController else { return }
        let appModel = AppModel.shared

        let items: [CPListItem]
        if appModel.localVideos.isEmpty {
            let emptyItem = CPListItem(text: "暂无本地视频", detailText: "请在手机端「视频」页导入本地视频")
            emptyItem.isEnabled = false
            items = [emptyItem]
        } else {
            items = appModel.localVideos.prefix(30).map { video -> CPListItem in
                let resume = appModel.localMediaStore.resumePosition(for: video.id)
                let detail = resume > 3
                    ? "续播 \(DLNADMRServer.formatHHMMSS(resume)) · \(video.formattedFileSize)"
                    : video.formattedFileSize
                let item = CPListItem(text: video.title, detailText: detail)
                item.handler = { [weak self] _, completion in
                    Task { @MainActor in
                        appModel.playLocalVideo(video)
                        self?.interfaceController?.popToRootTemplate(animated: true, completion: nil)
                    }
                    completion()
                }
                return item
            }
        }

        let list = CPListTemplate(title: "本地视频", sections: [CPListSection(items: items)])
        interfaceController.pushTemplate(list, animated: true, completion: nil)
    }

    private func presentBrowserSiteList() {
        guard let interfaceController else { return }
        let appModel = AppModel.shared

        let items = appModel.browserSites.prefix(24).map { site -> CPListItem in
            let item = CPListItem(
                text: site.title,
                detailText: URLNormalizer.displayAddress(for: site.urlString)
            )
            item.handler = { [weak self] _, completion in
                Task { @MainActor in
                    appModel.openBrowserSite(site, presentRemote: false)
                    self?.interfaceController?.popToRootTemplate(animated: true, completion: nil)
                }
                completion()
            }
            return item
        }

        let list = CPListTemplate(title: "常用站点", sections: [CPListSection(items: items)])
        interfaceController.pushTemplate(list, animated: true, completion: nil)
    }
}
