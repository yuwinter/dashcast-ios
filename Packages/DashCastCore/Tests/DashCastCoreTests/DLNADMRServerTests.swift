import Foundation
import Testing
@testable import DashCastCore

@Suite("DLNADMRServer End-to-End Tests")
struct DLNADMRServerTests {
    private final class CommandCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var commands: [DLNACommand] = []
        func append(_ cmd: DLNACommand) { lock.withLock { commands.append(cmd) } }
        func all() -> [DLNACommand] { lock.withLock { commands } }
    }

    @Test("Real DLNA HTTP/SOAP server serves description.xml and handles SetAVTransportURI, Play, Seek, GetPositionInfo, Volume")
    func endToEndDLNASOAPControl() async throws {
        let collector = CommandCollector()
        let server = DLNADMRServer(deviceName: "DashCast-9999", preferredPort: 0, enableSSDP: false)
        server.onCommand = { collector.append($0) }

        let port = try server.start()
        defer { server.stop() }
        #expect(port > 0)

        // 1. GET /description.xml
        let descURL = URL(string: "http://127.0.0.1:\(port)/description.xml")!
        let (descData, descResp) = try await URLSession.shared.data(from: descURL)
        #expect((descResp as? HTTPURLResponse)?.statusCode == 200)
        let descXML = String(data: descData, encoding: .utf8) ?? ""
        #expect(descXML.contains("<friendlyName>DashCast-9999</friendlyName>"))
        #expect(descXML.contains("urn:schemas-upnp-org:service:AVTransport:1"))

        // 2. POST SetAVTransportURI (with &amp; escaped query params + DIDL-Lite title)
        let avURL = URL(string: "http://127.0.0.1:\(port)/AVTransport/control")!
        let setURIBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              <u:CurrentURI>https://cdn.example.com/movie.mp4?token=abc&amp;uid=42</u:CurrentURI>
              <u:CurrentURIMetaData>&lt;DIDL-Lite&gt;&lt;item&gt;&lt;dc:title&gt;流浪地球2&lt;/dc:title&gt;&lt;/item&gt;&lt;/DIDL-Lite&gt;</u:CurrentURIMetaData>
            </u:SetAVTransportURI>
          </s:Body>
        </s:Envelope>
        """
        _ = try await sendSOAP(url: avURL, action: "urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI", body: setURIBody)

        // 3. Play + Seek + GetPositionInfo
        _ = try await sendSOAP(url: avURL, action: "urn:schemas-upnp-org:service:AVTransport:1#Play", body: "<Play/>")
        _ = try await sendSOAP(
            url: avURL,
            action: "urn:schemas-upnp-org:service:AVTransport:1#Seek",
            body: "<u:Seek><Unit>REL_TIME</Unit><Target>00:05:30</Target></u:Seek>"
        )

        server.updateSnapshot {
            $0.durationSeconds = 3661
            $0.positionSeconds = 330
        }
        let posXML = try await sendSOAP(url: avURL, action: "urn:schemas-upnp-org:service:AVTransport:1#GetPositionInfo", body: "<GetPositionInfo/>")
        #expect(posXML.contains("<TrackDuration>01:01:01</TrackDuration>"))
        #expect(posXML.contains("<RelTime>00:05:30</RelTime>"))

        // 4. RenderingControl SetVolume & GetVolume
        let rcURL = URL(string: "http://127.0.0.1:\(port)/RenderingControl/control")!
        _ = try await sendSOAP(
            url: rcURL,
            action: "urn:schemas-upnp-org:service:RenderingControl:1#SetVolume",
            body: "<u:SetVolume><DesiredVolume>75</DesiredVolume></u:SetVolume>"
        )
        let volXML = try await sendSOAP(url: rcURL, action: "urn:schemas-upnp-org:service:RenderingControl:1#GetVolume", body: "<GetVolume/>")
        #expect(volXML.contains("<CurrentVolume>75</CurrentVolume>"))

        let commands = collector.all()
        #expect(commands == [
            .loadURI(urlString: "https://cdn.example.com/movie.mp4?token=abc&uid=42", title: "流浪地球2"),
            .play,
            .seek(seconds: 330),
            .setVolume(percent: 75)
        ])
    }

    private func sendSOAP(url: URL, action: String, body: String) async throws -> String {
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = "POST"
        req.setValue("\"\(action)\"", forHTTPHeaderField: "SOAPACTION")
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(body.utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200)
        return String(data: data, encoding: .utf8) ?? ""
    }
}
