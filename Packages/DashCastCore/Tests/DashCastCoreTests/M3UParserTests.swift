import Foundation
import Testing
@testable import DashCastCore

@Suite("M3UParser Tests")
struct M3UParserTests {

    @Test("Parses standard EXTINF with attributes, VLC options, and inline headers")
    func parseStandardAndExtendedM3U() {
        let sample = """
        \u{FEFF}#EXTM3U
        #EXTINF:-1 tvg-id="cctv1" tvg-name="CCTV1" tvg-logo="https://img.example.com/1.png" group-title="央视频道",CCTV-1 综合
        #EXTVLCOPT:http-user-agent=DashCastTestUA/1.0
        #EXTVLCOPT:http-referrer=https://tv.example.com/
        https://live.example.com/cctv1/index.m3u8

        #EXTINF:-1 group-title="地方卫视",四川卫视
        http://192.168.1.2:8080/hls/sichuan.m3u8|User-Agent=CustomPlayer&Referer=http://iptv.local

        invalid_not_a_url
        """

        let result = M3UParser.parse(sample)
        #expect(result.channels.count == 2)
        #expect(result.skippedLines == 1)

        let first = result.channels[0]
        #expect(first.name == "CCTV-1 综合")
        #expect(first.group == "央视频道")
        #expect(first.tvgID == "cctv1")
        #expect(first.logoURL == "https://img.example.com/1.png")
        #expect(first.userAgent == "DashCastTestUA/1.0")
        #expect(first.referer == "https://tv.example.com/")
        #expect(first.streamURL == "https://live.example.com/cctv1/index.m3u8")

        let second = result.channels[1]
        #expect(second.name == "四川卫视")
        #expect(second.group == "地方卫视")
        #expect(second.streamURL == "http://192.168.1.2:8080/hls/sichuan.m3u8")
        #expect(second.userAgent == "CustomPlayer")
        #expect(second.referer == "http://iptv.local")
    }

    @Test("Parses Chinese TXT genre format and deduplicates identical channels")
    func parseGenreTxtAndDeduplicate() {
        let txt = """
        热门卫视,#genre#
        四川卫视,http://example.com/sc.m3u8
        四川卫视,http://example.com/sc.m3u8
        湖南卫视,https://example.com/hn.m3u8
        """

        let result = M3UParser.parse(txt)
        #expect(result.channels.count == 2)
        #expect(result.channels[0].group == "热门卫视")
        #expect(result.channels[0].name == "四川卫视")
        #expect(result.channels[1].name == "湖南卫视")
    }

    @Test("Round-trip export and re-parse preserves channels and headers")
    func roundTripExport() {
        let original = [
            TVChannel(
                name: "CCTV-5 体育",
                group: "体育",
                sourceMode: .m3u,
                streamURL: "https://live.example.com/cctv5.m3u8",
                logoURL: "https://img.example.com/5.png",
                tvgID: "cctv5",
                userAgent: "MyUA",
                referer: "https://ref.example.com"
            )
        ]

        let exported = M3UParser.export(channels: original)
        let reparsed = M3UParser.parse(exported)
        #expect(reparsed.channels.count == 1)
        #expect(reparsed.channels[0].name == "CCTV-5 体育")
        #expect(reparsed.channels[0].group == "体育")
        #expect(reparsed.channels[0].userAgent == "MyUA")
        #expect(reparsed.channels[0].referer == "https://ref.example.com")
    }
}
