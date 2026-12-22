import Foundation
import Testing
@testable import DashCastCore

@Suite("ChannelCatalogStore Tests")
struct ChannelCatalogStoreTests {

    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.dashcast.test.catalog.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("Built-in Yangshipin catalog loads Sichuan TV first with valid official URL")
    func builtInYangshipinCatalog() {
        let store = ChannelCatalogStore(defaults: makeIsolatedDefaults())
        #expect(store.selectedMode == .yangshipin)
        #expect(store.yangshipinChannels.count >= 20)
        #expect(store.currentChannel?.name == "四川卫视")
        #expect(store.currentChannel?.yangshipinPID == "600002516")
        #expect(store.currentChannel?.resolvedWebURL?.absoluteString == "https://www.yangshipin.cn/tv/home?pid=600002516")
    }

    @Test("Previous and next channel wrap around cleanly")
    func channelNavigationWrapAround() {
        let store = ChannelCatalogStore(defaults: makeIsolatedDefaults())
        let first = store.currentChannel!
        let wrappedPrev = store.previousChannel()
        #expect(wrappedPrev?.id == store.yangshipinChannels.last?.id)

        let wrappedNext = store.nextChannel()
        #expect(wrappedNext?.id == first.id)

        // 交叉验证：跳过已标记失效的频道 ID
        let secondID = store.yangshipinChannels[1].id
        let thirdID = store.yangshipinChannels[2].id
        let skippedNext = store.nextChannel(excludingIDs: [secondID])
        #expect(skippedNext?.id == thirdID)
        let skippedPrev = store.previousChannel(excludingIDs: [secondID])
        #expect(skippedPrev?.id == first.id)
    }

    @Test("Importing M3U populates channels, subscriptions, and supports persistence")
    func m3uImportAndPersistence() {
        let suite = "com.dashcast.test.catalog.persist.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ChannelCatalogStore(defaults: defaults)
        let m3u = """
        #EXTM3U
        #EXTINF:-1 group-title="高清",CCTV-1
        https://stream.example.com/1.m3u8
        #EXTINF:-1 group-title="高清",四川卫视
        https://stream.example.com/sc.m3u8
        """

        let result = store.importM3UContent(m3u, sourceName: "家庭 IPTV", sourceURL: "http://nas.local/iptv.m3u")
        #expect(result.channels.count == 2)
        store.setMode(.m3u)
        store.selectChannel(result.channels[1])
        store.toggleFavorite(channelID: result.channels[1].id)

        let reloaded = ChannelCatalogStore(defaults: defaults)
        #expect(reloaded.selectedMode == .m3u)
        #expect(reloaded.m3uChannels.count == 2)
        #expect(reloaded.subscriptions.first?.name == "家庭 IPTV")
        #expect(reloaded.currentChannel?.name == "四川卫视")
        #expect(reloaded.isFavorite(channelID: result.channels[1].id))

        if let subID = reloaded.subscriptions.first?.id {
            reloaded.removeSubscription(id: subID)
            #expect(reloaded.subscriptions.isEmpty)
        }
    }

    @Test("User can override a Yangshipin channel with a custom HLS stream URL")
    func overrideYangshipinChannelStream() {
        let store = ChannelCatalogStore(defaults: makeIsolatedDefaults())
        var sichuan = store.currentChannel!
        #expect(!sichuan.prefersNativeStream)

        sichuan.streamURL = "http://192.168.1.5/sichuan.m3u8"
        store.updateChannel(sichuan)

        #expect(store.currentChannel?.prefersNativeStream == true)
        #expect(store.currentChannel?.resolvedStreamURL?.absoluteString == "http://192.168.1.5/sichuan.m3u8")
    }
}
