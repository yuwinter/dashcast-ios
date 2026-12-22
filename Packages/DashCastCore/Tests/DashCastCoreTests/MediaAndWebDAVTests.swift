import Foundation
import Testing
@testable import DashCastCore

@Suite("WebDAVClient & LocalMediaStore & ChannelSpeedTester Tests")
struct MediaAndWebDAVTests {

    @Test("Parses WebDAV PROPFIND XML with namespaces, Chinese percent-encoded filenames, and filters media files")
    func parseWebDAVPropfind() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/dav/movies/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/movies/4K%E5%A4%A7%E7%89%87/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/movies/%E6%B5%81%E6%B5%AA%E5%9C%B0%E7%90%83.mp4</D:href>
            <D:propstat><D:prop>
              <D:getcontentlength>2147483648</D:getcontentlength>
              <D:getcontenttype>video/mp4</D:getcontenttype>
            </D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/movies/readme.txt</D:href>
            <D:propstat><D:prop>
              <D:getcontentlength>128</D:getcontentlength>
              <D:getcontenttype>text/plain</D:getcontenttype>
            </D:prop></D:propstat>
          </D:response>
        </D:multistatus>
        """

        let baseURL = URL(string: "http://192.168.1.10:5244/dav/movies/")!
        let entries = WebDAVClient.parsePropfindXML(data: Data(xml.utf8), requestURL: baseURL)

        #expect(entries.count == 2) // 过滤掉目录本身和 readme.txt
        #expect(entries[0].isDirectory == true)
        #expect(entries[0].name == "4K大片")
        #expect(entries[1].isDirectory == false)
        #expect(entries[1].name == "流浪地球.mp4")
        #expect(entries[1].isPlayableMedia == true)
        #expect(entries[1].formattedSize == "2.00 GB")

        let server = WebDAVServerConfig(name: "Alist", baseURLString: "192.168.1.10:5244/dav", username: "admin", password: "secret")
        #expect(server.authorizationHeaderValue == "Basic YWRtaW46c2VjcmV0")
        #expect(server.normalizedBaseURL?.absoluteString == "http://192.168.1.10:5244/dav/")

        // 交叉验证：无末尾斜杠的基础地址 + 相对路径 href 不会丢失 /dav 目录层级
        let relativeXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
          <d:response><d:href>series/ep01.mkv</d:href><d:propstat><d:prop><d:getcontentlength>1024</d:getcontentlength></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let noSlashURL = URL(string: "http://192.168.1.10:5244/dav")!
        let relEntries = WebDAVClient.parsePropfindXML(data: Data(relativeXML.utf8), requestURL: noSlashURL)
        #expect(relEntries.count == 1)
        #expect(relEntries[0].url.absoluteString == "http://192.168.1.10:5244/dav/series/ep01.mkv")
    }

    @Test("LocalMediaStore persists videos and resets resume progress near end of playback")
    func localMediaStoreResumeProgress() {
        let suite = "com.dashcast.test.localmedia.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = LocalMediaStore(defaults: defaults)
        let item = store.addItem(LocalVideoItem(title: "测试电影", fileName: "demo.mp4", fileSizeBytes: 52_428_800, durationSeconds: 600))
        #expect(item.formattedFileSize == "50.0 MB")

        store.saveProgress(mediaKey: item.id, positionSeconds: 180, durationSeconds: 600)
        #expect(store.resumePosition(for: item.id) == 180)
        #expect(abs((store.progressRecord(for: item.id)?.progressFraction ?? 0) - 0.3) < 0.001)

        // 重新加载校验持久化
        let reloaded = LocalMediaStore(defaults: defaults)
        #expect(reloaded.items.count == 1)
        #expect(reloaded.resumePosition(for: item.id) == 180)

        // 播到末尾最后 3 秒自动清零进度
        reloaded.saveProgress(mediaKey: item.id, positionSeconds: 597, durationSeconds: 600)
        #expect(reloaded.resumePosition(for: item.id) == 0)
    }

    @Test("ChannelSpeedTester distinguishes reachable HTTP streams from unreachable dead streams")
    func speedTesterReachableAndDead() async throws {
        // 借用本地 DLNA HTTP 服务作为可达测试目标
        let server = DLNADMRServer(deviceName: "ProbeTarget", preferredPort: 0, enableSSDP: false)
        let port = try server.start()
        defer { server.stop() }

        let goodChannel = TVChannel(
            id: "ch-good",
            name: "可用频道",
            sourceMode: .m3u,
            streamURL: "http://127.0.0.1:\(port)/description.xml"
        )
        let deadChannel = TVChannel(
            id: "ch-dead",
            name: "死链频道",
            sourceMode: .m3u,
            streamURL: "http://127.0.0.1:1/dead.m3u8"
        )

        let results = await ChannelSpeedTester.probeAll(
            channels: [goodChannel, deadChannel],
            maxConcurrency: 2,
            timeoutSeconds: 2.0
        )

        #expect(results["ch-good"]?.isReachable == true)
        #expect((results["ch-good"]?.latencyMs ?? 0) > 0)
        #expect(results["ch-dead"]?.isReachable == false)
        #expect(results["ch-dead"]?.badgeText == "失效")
    }
}
