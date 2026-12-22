import Foundation
import Testing
@testable import DashCastCore

@Suite("SessionCoordinator & SettingsStore Tests")
struct SessionCoordinatorTests {

    @Test("Settings clamp audio-video sync offset into [-1.0, +5.0] and persist")
    func settingsClampingAndPersistence() {
        let suite = "com.dashcast.test.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        #expect(store.settings.videoRenderMode == .metalCompatible)
        #expect(store.settings.webProjectionMode == .frameCapture)

        store.update {
            $0.deviceName = "DashCast-1240"
            $0.audioVideoSyncOffsetSeconds = 9.9
            $0.mirrorQuality = .fluid720p60
        }
        #expect(store.settings.audioVideoSyncOffsetSeconds == 5.0)

        store.update {
            $0.audioVideoSyncOffsetSeconds = -4.2
        }
        #expect(store.settings.audioVideoSyncOffsetSeconds == -1.0)

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.settings.deviceName == "DashCast-1240")
        #expect(reloaded.settings.audioVideoSyncOffsetSeconds == -1.0)
        #expect(reloaded.settings.mirrorQuality == .fluid720p60)
    }

    @Test("SessionCoordinator enforces mutually exclusive projection transitions")
    func coordinatorProjectionTransitions() {
        let coordinator = SessionCoordinator()
        var changeCount = 0
        coordinator.onStateChange = { _ in changeCount += 1 }

        coordinator.setCarPlayConnection(connected: true, screenSizeDescription: "1280×720")
        #expect(coordinator.state.isCarPlayConnected)

        let channel = ChannelCatalogStore.defaultYangshipinChannels[0]
        coordinator.startTV(channel: channel)
        #expect(coordinator.state.isTVPlaying)
        #expect(coordinator.state.projectionMode == .tv(channelID: channel.id, channelName: "四川卫视", sourceMode: .yangshipin))

        // 开启镜像应自动结束电视播放
        coordinator.startMirroring()
        #expect(!coordinator.state.isTVPlaying)
        #expect(coordinator.state.projectionMode == .mirror)
        #expect(coordinator.state.mirrorTelemetry.isBroadcasting)

        // 停止镜像退回待机
        coordinator.stopMirroring()
        #expect(coordinator.state.projectionMode == .standby)
        #expect(!coordinator.state.mirrorTelemetry.isBroadcasting)

        // 打开浏览器投屏
        coordinator.startBrowser(urlString: "https://v.qq.com", title: "腾讯视频")
        #expect(coordinator.state.projectionMode == .browser(urlString: "https://v.qq.com", title: "腾讯视频"))
        #expect(changeCount >= 5)

        // 主导航 4 Tab 与预留 1 Tab 检查
        #expect(DashCastTab.primaryTabs == [.tv, .video, .browser, .mirror])
        #expect(DashCastTab.reservedTabs == [.photos])
    }
}
