import Foundation
import Testing
@testable import DashCastCore

@Suite("BrowserBookmarkStore & URLNormalizer Tests")
struct BrowserBookmarkStoreTests {

    @Test("Normalizes bare domains, local IPs, offline 2048, and search keywords")
    func urlNormalization() {
        #expect(URLNormalizer.normalize("v.qq.com")?.absoluteString == "https://v.qq.com")
        #expect(URLNormalizer.normalize("https://m.bilibili.com/video/1")?.absoluteString == "https://m.bilibili.com/video/1")
        #expect(URLNormalizer.normalize("192.168.1.10:8080")?.absoluteString == "http://192.168.1.10:8080")
        #expect(URLNormalizer.normalize("2048")?.absoluteString == URLNormalizer.offline2048Scheme)

        let searchURL = URLNormalizer.normalize("丰田 卡罗拉 车机")
        #expect(searchURL?.host == "m.baidu.com")

        #expect(URLNormalizer.displayAddress(for: "https://www.douyin.com/discover") == "douyin.com")
        #expect(URLNormalizer.displayAddress(for: URLNormalizer.offline2048Scheme) == "2048（内置离线）")
    }

    @Test("Default quick sites match expected 8 sites and custom bookmarks persist")
    func quickSitesAndCustomBookmarks() {
        let suite = "com.dashcast.test.browser.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = BrowserBookmarkStore(defaults: defaults)
        let titles = store.builtInSites.map(\.title)
        #expect(titles == ["央视频", "爱奇艺", "哔哩哔哩", "腾讯视频", "优酷", "抖音", "芒果 TV", "2048"])
        #expect(store.builtInSites.last?.bundledResourceName == "game2048")

        let added = store.addCustomSite(title: "我的 NAS", rawURL: "192.168.31.100:5000")
        #expect(added != nil)
        store.recordVisit("m.bilibili.com")

        let reloaded = BrowserBookmarkStore(defaults: defaults)
        #expect(reloaded.customSites.count == 1)
        #expect(reloaded.customSites[0].urlString == "http://192.168.31.100:5000")
        #expect(reloaded.lastURLString == "https://m.bilibili.com")
        #expect(reloaded.recentURLs.first == "https://m.bilibili.com")
    }
}
