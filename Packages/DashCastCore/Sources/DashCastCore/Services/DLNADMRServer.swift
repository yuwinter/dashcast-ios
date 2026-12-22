import Foundation
import Darwin

/// DLNA 接收端收到的远端指令事件（来自 B站 / 爱奇艺 / 腾讯视频 / 夸克网盘 / 局域网其他手机）
public enum DLNACommand: Equatable, Sendable {
    case loadURI(urlString: String, title: String?)
    case play
    case pause
    case stop
    case seek(seconds: Double)
    case setVolume(percent: Int)
}

/// DLNA 播放状态快照（供 GetTransportInfo / GetPositionInfo 实时反馈给推流端进度条）
public struct DLNAPlaybackSnapshot: Equatable, Sendable {
    public var transportState: String // STOPPED / PLAYING / PAUSED_PLAYBACK / TRANSITIONING
    public var currentURI: String
    public var currentTitle: String
    public var durationSeconds: Double
    public var positionSeconds: Double
    public var volumePercent: Int

    public init(
        transportState: String = "STOPPED",
        currentURI: String = "",
        currentTitle: String = "",
        durationSeconds: Double = 0,
        positionSeconds: Double = 0,
        volumePercent: Int = 100
    ) {
        self.transportState = transportState
        self.currentURI = currentURI
        self.currentTitle = currentTitle
        self.durationSeconds = durationSeconds
        self.positionSeconds = positionSeconds
        self.volumePercent = volumePercent
    }
}

/// 获取本机局域网 IPv4 地址（优先 Wi-Fi en0 / 个人热点 bridge100）
public enum NetworkInterfaceHelper {
    public static func localIPv4Address() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return "127.0.0.1"
        }
        defer { freeifaddrs(ifaddr) }

        var preferred: [String: String] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }

            let name = String(cString: current.pointee.ifa_name)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(decoding: hostname.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
                if !ip.hasPrefix("169.254.") {
                    preferred[name] = ip
                }
            }
        }

        for iface in ["en0", "en1", "bridge100", "pdp_ip0"] {
            if let ip = preferred[iface] { return ip }
        }
        return preferred.values.first ?? "127.0.0.1"
    }
}

/// 轻量级零依赖 DLNA / UPnP AV 1.0 数字媒体渲染器（DMR）：
/// - 内置 HTTP/SOAP 控制服务端（/description.xml、/AVTransport/control、/RenderingControl/control）
/// - 内置 SSDP UDP 组播发现服务（239.255.255.250:1900 响应 M-SEARCH + 主动广播 NOTIFY）
/// - 支持在任意视频 App / 网盘 App 点击「TV 投屏」发现本设备并推送视频到 CarPlay
public final class DLNADMRServer: @unchecked Sendable {
    public let preferredPort: UInt16
    public let enableSSDP: Bool
    public let udn: String

    private let lock = NSLock()
    private var deviceName: String
    private var snapshot = DLNAPlaybackSnapshot()
    private var httpListenFD: Int32 = -1
    private var ssdpFD: Int32 = -1
    private var isRunning = false
    public private(set) var boundPort: UInt16 = 0
    public private(set) var advertiseIP: String = "127.0.0.1"

    nonisolated(unsafe) private var notifyTimer: DispatchSourceTimer?
    private let httpQueue = DispatchQueue(label: "com.dashcast.dlna.http", qos: .userInitiated, attributes: .concurrent)
    private let acceptQueue = DispatchQueue(label: "com.dashcast.dlna.accept", qos: .userInitiated)
    private let ssdpQueue = DispatchQueue(label: "com.dashcast.dlna.ssdp", qos: .utility)

    public var onCommand: (@Sendable (DLNACommand) -> Void)?

    public init(
        deviceName: String,
        preferredPort: UInt16 = 49152,
        enableSSDP: Bool = true,
        udn: String = "uuid:dashcast-dmr-0001-1240"
    ) {
        self.deviceName = deviceName
        self.preferredPort = preferredPort
        self.enableSSDP = enableSSDP
        self.udn = udn
    }

    deinit {
        stop()
    }

    public func updateDeviceName(_ name: String) {
        lock.withLock { self.deviceName = name }
    }

    public func updateSnapshot(_ transform: (inout DLNAPlaybackSnapshot) -> Void) {
        lock.withLock { transform(&snapshot) }
    }

    public var currentSnapshot: DLNAPlaybackSnapshot {
        lock.withLock { snapshot }
    }

    @discardableResult
    public func start() throws -> UInt16 {
        let alreadyRunning: UInt16? = lock.withLock { isRunning ? boundPort : nil }
        if let port = alreadyRunning { return port }

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw UnixSocketError.socketCreationFailed(errno) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        if !bindAny(fd: fd, port: preferredPort) {
            guard bindAny(fd: fd, port: 0) else {
                let err = errno
                Darwin.close(fd)
                throw UnixSocketError.bindFailed(err)
            }
        }

        var actualAddr = sockaddr_in()
        var actualLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameOK = withUnsafeMutablePointer(to: &actualAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &actualLen)
            }
        }
        let resolvedPort = (nameOK == 0) ? UInt16(bigEndian: actualAddr.sin_port) : preferredPort

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw UnixSocketError.listenFailed(err)
        }

        let ip = NetworkInterfaceHelper.localIPv4Address()
        lock.withLock {
            httpListenFD = fd
            boundPort = resolvedPort
            advertiseIP = ip
            isRunning = true
        }

        acceptQueue.async { [weak self] in
            self?.httpAcceptLoop(listenFD: fd)
        }

        if enableSSDP {
            startSSDP(port: resolvedPort)
        }

        return resolvedPort
    }

    public func stop() {
        notifyTimer?.cancel()
        notifyTimer = nil
        let (hfd, sfd) = lock.withLock { () -> (Int32, Int32) in
            isRunning = false
            let h = httpListenFD
            let s = ssdpFD
            httpListenFD = -1
            ssdpFD = -1
            boundPort = 0
            return (h, s)
        }

        if hfd >= 0 {
            Darwin.shutdown(hfd, SHUT_RDWR)
            Darwin.close(hfd)
        }
        if sfd >= 0 {
            Darwin.close(sfd)
        }
    }

    // MARK: - HTTP / SOAP Server

    private func bindAny(fd: Int32, port: UInt16) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private func httpAcceptLoop(listenFD: Int32) {
        while lock.withLock({ isRunning }) {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
            }
            if cfd < 0 {
                if errno == EINTR { continue }
                break
            }
            httpQueue.async { [weak self] in
                self?.handleHTTPClient(fd: cfd)
            }
        }
    }

    private func handleHTTPClient(fd: Int32) {
        defer {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let rawRequest = readHTTPRequest(fd: fd),
              let parsed = parseHTTPRequest(rawRequest) else {
            return
        }

        let responseData = routeHTTPRequest(parsed)
        sendAll(fd: fd, data: responseData)
    }

    private func readHTTPRequest(fd: Int32) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        var expectedTotalLength: Int?

        while data.count < 256 * 1024 {
            let n = buf.withUnsafeMutableBytes { rawBuf in
                Darwin.recv(fd, rawBuf.baseAddress, rawBuf.count, 0)
            }
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])

            if expectedTotalLength == nil,
               let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) {
                let headerText = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
                var contentLength = 0
                for line in headerText.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("content-length:") {
                        let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                        contentLength = Int(val) ?? 0
                    }
                }
                expectedTotalLength = headerEnd.upperBound + contentLength
            }

            if let expected = expectedTotalLength, data.count >= expected {
                break
            }
        }

        return data.isEmpty ? nil : data
    }

    private struct ParsedHTTPRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: String
    }

    private func parseHTTPRequest(_ data: Data) -> ParsedHTTPRequest? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerStr = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let path = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }
        let rawBodySlice: Data
        if let lenStr = headers["content-length"], let contentLen = Int(lenStr), contentLen >= 0 {
            let endIdx = min(data.endIndex, headerEnd.upperBound + contentLen)
            rawBodySlice = data[headerEnd.upperBound..<endIdx]
        } else {
            rawBodySlice = data[headerEnd.upperBound...]
        }
        let body = String(data: rawBodySlice, encoding: .utf8) ?? ""
        return ParsedHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func routeHTTPRequest(_ req: ParsedHTTPRequest) -> Data {
        if req.method == "GET" {
            switch req.path {
            case "/description.xml", "/":
                return httpXMLResponse(body: makeDescriptionXML())
            case "/AVTransport/scpd.xml":
                return httpXMLResponse(body: Self.avTransportSCPD)
            case "/RenderingControl/scpd.xml":
                return httpXMLResponse(body: Self.renderingControlSCPD)
            case "/ConnectionManager/scpd.xml":
                return httpXMLResponse(body: Self.connectionManagerSCPD)
            default:
                return httpNotFoundResponse()
            }
        }

        if req.method == "POST" {
            let soapAction = (req.headers["soapaction"] ?? "").replacingOccurrences(of: "\"", with: "")
            let actionName = soapAction.split(separator: "#").last.map(String.init) ?? ""
            if req.path.contains("AVTransport") {
                return handleAVTransportAction(actionName, body: req.body)
            } else if req.path.contains("RenderingControl") {
                return handleRenderingControlAction(actionName, body: req.body)
            } else if req.path.contains("ConnectionManager") {
                return handleConnectionManagerAction(actionName)
            }
        }

        if req.method == "SUBSCRIBE" {
            let sid = "uuid:sub-\(UUID().uuidString.prefix(8))"
            let res = "HTTP/1.1 200 OK\r\nSID: \(sid)\r\nTIMEOUT: Second-1800\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            return Data(res.utf8)
        }

        return httpNotFoundResponse()
    }

    private func handleAVTransportAction(_ action: String, body: String) -> Data {
        let service = "urn:schemas-upnp-org:service:AVTransport:1"
        switch action {
        case "SetAVTransportURI", "SetNextAVTransportURI":
            let rawURI = Self.extractXMLTag("CurrentURI", from: body) ?? ""
            let cleanURI = Self.unescapeXML(rawURI).trimmingCharacters(in: .whitespacesAndNewlines)
            let metaRaw = Self.unescapeXML(Self.extractXMLTag("CurrentURIMetaData", from: body) ?? "")
            let title = Self.extractXMLTag("dc:title", from: metaRaw)
                ?? Self.extractXMLTag("title", from: metaRaw)
            if !cleanURI.isEmpty {
                lock.withLock {
                    snapshot.currentURI = cleanURI
                    snapshot.currentTitle = title ?? URL(string: cleanURI)?.lastPathComponent ?? "DLNA 视频"
                    snapshot.transportState = "TRANSITIONING"
                }
                onCommand?(.loadURI(urlString: cleanURI, title: title))
            }
            return soapResponse(service: service, action: action, innerXML: "")

        case "Play":
            lock.withLock { snapshot.transportState = "PLAYING" }
            onCommand?(.play)
            return soapResponse(service: service, action: action, innerXML: "")

        case "Pause":
            lock.withLock { snapshot.transportState = "PAUSED_PLAYBACK" }
            onCommand?(.pause)
            return soapResponse(service: service, action: action, innerXML: "")

        case "Stop":
            lock.withLock { snapshot.transportState = "STOPPED" }
            onCommand?(.stop)
            return soapResponse(service: service, action: action, innerXML: "")

        case "Seek":
            let target = Self.extractXMLTag("Target", from: body) ?? "00:00:00"
            let seconds = Self.parseHHMMSS(target)
            onCommand?(.seek(seconds: seconds))
            return soapResponse(service: service, action: action, innerXML: "")

        case "GetTransportInfo":
            let state = lock.withLock { snapshot.transportState }
            let xml = "<CurrentTransportState>\(state)</CurrentTransportState><CurrentTransportStatus>OK</CurrentTransportStatus><CurrentSpeed>1</CurrentSpeed>"
            return soapResponse(service: service, action: action, innerXML: xml)

        case "GetPositionInfo":
            let snap = lock.withLock { snapshot }
            let dur = Self.formatHHMMSS(snap.durationSeconds)
            let pos = Self.formatHHMMSS(snap.positionSeconds)
            let uri = Self.escapeXML(snap.currentURI)
            let xml = """
            <Track>1</Track><TrackDuration>\(dur)</TrackDuration><TrackMetaData></TrackMetaData><TrackURI>\(uri)</TrackURI><RelTime>\(pos)</RelTime><AbsTime>\(pos)</AbsTime><RelCount>2147483647</RelCount><AbsCount>2147483647</AbsCount>
            """
            return soapResponse(service: service, action: action, innerXML: xml)

        case "GetMediaInfo":
            let snap = lock.withLock { snapshot }
            let dur = Self.formatHHMMSS(snap.durationSeconds)
            let uri = Self.escapeXML(snap.currentURI)
            let xml = "<NrTracks>1</NrTracks><MediaDuration>\(dur)</MediaDuration><CurrentURI>\(uri)</CurrentURI><CurrentURIMetaData></CurrentURIMetaData><NextURI></NextURI><NextURIMetaData></NextURIMetaData><PlayMedium>NETWORK</PlayMedium><RecordMedium>NOT_IMPLEMENTED</RecordMedium><WriteStatus>NOT_IMPLEMENTED</WriteStatus>"
            return soapResponse(service: service, action: action, innerXML: xml)

        default:
            return soapResponse(service: service, action: action, innerXML: "")
        }
    }

    private func handleRenderingControlAction(_ action: String, body: String) -> Data {
        let service = "urn:schemas-upnp-org:service:RenderingControl:1"
        switch action {
        case "GetVolume":
            let vol = lock.withLock { snapshot.volumePercent }
            return soapResponse(service: service, action: action, innerXML: "<CurrentVolume>\(vol)</CurrentVolume>")
        case "SetVolume":
            if let str = Self.extractXMLTag("DesiredVolume", from: body), let vol = Int(str) {
                let clamped = min(max(vol, 0), 100)
                lock.withLock { snapshot.volumePercent = clamped }
                onCommand?(.setVolume(percent: clamped))
            }
            return soapResponse(service: service, action: action, innerXML: "")
        case "GetMute":
            return soapResponse(service: service, action: action, innerXML: "<CurrentMute>0</CurrentMute>")
        default:
            return soapResponse(service: service, action: action, innerXML: "")
        }
    }

    private func handleConnectionManagerAction(_ action: String) -> Data {
        let service = "urn:schemas-upnp-org:service:ConnectionManager:1"
        if action == "GetProtocolInfo" {
            let sink = "http-get:*:video/mp4:*,http-get:*:video/quicktime:*,http-get:*:application/vnd.apple.mpegurl:*,http-get:*:application/x-mpegURL:*,http-get:*:video/MP2T:*,http-get:*:video/*:*"
            return soapResponse(service: service, action: action, innerXML: "<Source></Source><Sink>\(sink)</Sink>")
        }
        return soapResponse(service: service, action: action, innerXML: "")
    }

    // MARK: - SSDP Multicast Discovery (239.255.255.250:1900)

    private func startSSDP(port: UInt16) {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))

        var bindAddr = sockaddr_in()
        bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddr.sin_family = sa_family_t(AF_INET)
        bindAddr.sin_port = UInt16(1900).bigEndian
        bindAddr.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindOK = withUnsafePointer(to: &bindAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOK == 0 else {
            Darwin.close(fd)
            return
        }

        // 加入 SSDP 组播组 239.255.255.250
        var mreq = ip_mreq()
        inet_pton(AF_INET, "239.255.255.250", &mreq.imr_multiaddr)
        mreq.imr_interface = in_addr(s_addr: INADDR_ANY)
        setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))

        lock.withLock { ssdpFD = fd }

        ssdpQueue.async { [weak self] in
            self?.sendSSDPNotifyAlive(fd: fd, httpPort: port)
            self?.ssdpListenLoop(fd: fd, httpPort: port)
        }

        let timer = DispatchSource.makeTimerSource(queue: ssdpQueue)
        timer.schedule(deadline: .now() + 15.0, repeating: 15.0)
        timer.setEventHandler { [weak self] in
            self?.sendSSDPNotifyAlive(fd: fd, httpPort: port)
        }
        timer.resume()
        notifyTimer = timer
    }

    private func ssdpListenLoop(fd: Int32, httpPort: UInt16) {
        var buf = [UInt8](repeating: 0, count: 4096)
        while lock.withLock({ isRunning }) {
            var srcAddr = sockaddr_in()
            var srcLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = buf.withUnsafeMutableBytes { rawBuf in
                withUnsafeMutablePointer(to: &srcAddr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        Darwin.recvfrom(fd, rawBuf.baseAddress, rawBuf.count, 0, sockPtr, &srcLen)
                    }
                }
            }
            if n <= 0 {
                if errno == EINTR { continue }
                break
            }

            let message = String(bytes: buf[0..<n], encoding: .utf8) ?? ""
            guard message.uppercased().hasPrefix("M-SEARCH") else { continue }

            let ip = NetworkInterfaceHelper.localIPv4Address()
            lock.withLock { advertiseIP = ip }
            let location = "http://\(ip):\(httpPort)/description.xml"

            let allTargets = [
                "upnp:rootdevice",
                udn,
                "urn:schemas-upnp-org:device:MediaRenderer:1",
                "urn:schemas-upnp-org:service:AVTransport:1",
                "urn:schemas-upnp-org:service:RenderingControl:1"
            ]

            let requestedST = Self.extractHeader("st", from: message) ?? "ssdp:all"
            let responseTargets: [String]
            if requestedST.caseInsensitiveCompare("ssdp:all") == .orderedSame {
                responseTargets = allTargets
            } else if let matched = allTargets.first(where: { $0.caseInsensitiveCompare(requestedST) == .orderedSame }) {
                responseTargets = [matched]
            } else {
                continue
            }

            for st in responseTargets {
                let response = makeSSDPResponse(location: location, searchTarget: st)
                let bytes = Array(response.utf8)
                bytes.withUnsafeBytes { raw in
                    withUnsafePointer(to: &srcAddr) { addrPtr in
                        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                            _ = Darwin.sendto(fd, raw.baseAddress, bytes.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }
    }

    private func sendSSDPNotifyAlive(fd: Int32, httpPort: UInt16) {
        guard lock.withLock({ isRunning }) else { return }
        let ip = NetworkInterfaceHelper.localIPv4Address()
        lock.withLock { advertiseIP = ip }
        let location = "http://\(ip):\(httpPort)/description.xml"

        var multicastAddr = sockaddr_in()
        multicastAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        multicastAddr.sin_family = sa_family_t(AF_INET)
        multicastAddr.sin_port = UInt16(1900).bigEndian
        inet_pton(AF_INET, "239.255.255.250", &multicastAddr.sin_addr)

        let targets = [
            "upnp:rootdevice",
            udn,
            "urn:schemas-upnp-org:device:MediaRenderer:1",
            "urn:schemas-upnp-org:service:AVTransport:1"
        ]

        for nt in targets {
            let usn = (nt == udn) ? udn : "\(udn)::\(nt)"
            let packet = [
                "NOTIFY * HTTP/1.1",
                "HOST: 239.255.255.250:1900",
                "CACHE-CONTROL: max-age=1800",
                "LOCATION: \(location)",
                "NT: \(nt)",
                "NTS: ssdp:alive",
                "SERVER: iOS/18.0 UPnP/1.0 DashCast/1.0",
                "USN: \(usn)",
                "", ""
            ].joined(separator: "\r\n")

            let bytes = Array(packet.utf8)
            bytes.withUnsafeBytes { raw in
                withUnsafePointer(to: &multicastAddr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        _ = Darwin.sendto(fd, raw.baseAddress, bytes.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    private static func extractHeader(_ name: String, from rawMessage: String) -> String? {
        for line in rawMessage.components(separatedBy: "\r\n") {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if k == name.lowercased() {
                    return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }

    private func makeSSDPResponse(location: String, searchTarget: String) -> String {
        let usn = (searchTarget == udn) ? udn : "\(udn)::\(searchTarget)"
        return [
            "HTTP/1.1 200 OK",
            "CACHE-CONTROL: max-age=1800",
            "EXT:",
            "LOCATION: \(location)",
            "SERVER: iOS/18.0 UPnP/1.0 DashCast/1.0",
            "ST: \(searchTarget)",
            "USN: \(usn)",
            "", ""
        ].joined(separator: "\r\n")
    }

    // MARK: - XML / SOAP Builders & Parsers

    private func makeDescriptionXML() -> String {
        let name = Self.escapeXML(lock.withLock { deviceName })
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <specVersion><major>1</major><minor>0</minor></specVersion>
          <device>
            <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
            <friendlyName>\(name)</friendlyName>
            <manufacturer>DashCast</manufacturer>
            <modelName>DashCast CarPlay Renderer</modelName>
            <modelNumber>1.0</modelNumber>
            <UDN>\(udn)</UDN>
            <serviceList>
              <service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
                <SCPDURL>/AVTransport/scpd.xml</SCPDURL>
                <controlURL>/AVTransport/control</controlURL>
                <eventSubURL>/AVTransport/event</eventSubURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
                <SCPDURL>/RenderingControl/scpd.xml</SCPDURL>
                <controlURL>/RenderingControl/control</controlURL>
                <eventSubURL>/RenderingControl/event</eventSubURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
                <SCPDURL>/ConnectionManager/scpd.xml</SCPDURL>
                <controlURL>/ConnectionManager/control</controlURL>
                <eventSubURL>/ConnectionManager/event</eventSubURL>
              </service>
            </serviceList>
          </device>
        </root>
        """
    }

    private func soapResponse(service: String, action: String, innerXML: String) -> Data {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:\(action)Response xmlns:u="\(service)">\(innerXML)</u:\(action)Response>
          </s:Body>
        </s:Envelope>
        """
        return httpXMLResponse(body: xml)
    }

    private func httpXMLResponse(body: String) -> Data {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/xml; charset=\"utf-8\"\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\nEXT:\r\n\r\n"
        var out = Data(header.utf8)
        out.append(bodyData)
        return out
    }

    private func httpNotFoundResponse() -> Data {
        Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    }

    private func sendAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sentTotal = 0
            while sentTotal < data.count {
                let n = Darwin.send(fd, base.advanced(by: sentTotal), data.count - sentTotal, 0)
                if n > 0 { sentTotal += n }
                else if n < 0 && errno == EINTR { continue }
                else { break }
            }
        }
    }

    /// 提取 XML 标签内容，兼容带命名空间前缀的标签（如 `<u:CurrentURI>`、`<ns0:Target>`、`<dc:title>`）
    public static func extractXMLTag(_ tagName: String, from xml: String) -> String? {
        let localName: String
        if let colon = tagName.lastIndex(of: ":") {
            localName = String(tagName[tagName.index(after: colon)...])
        } else {
            localName = tagName
        }
        let escapedTag = NSRegularExpression.escapedPattern(for: localName)
        let pattern = "<(?:[a-zA-Z0-9_-]+:)?\(escapedTag)(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[a-zA-Z0-9_-]+:)?\(escapedTag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = xml as NSString
        guard let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    public static func unescapeXML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    public static func escapeXML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    public static func formatHHMMSS(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    public static func parseHHMMSS(_ raw: String) -> Double {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Double($0) }
        guard parts.count == 3 else { return parts.last ?? 0 }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    private static let avTransportSCPD = """
    <?xml version="1.0" encoding="utf-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0"><specVersion><major>1</major><minor>0</minor></specVersion><actionList><action><name>SetAVTransportURI</name></action><action><name>Play</name></action><action><name>Pause</name></action><action><name>Stop</name></action><action><name>Seek</name></action><action><name>GetTransportInfo</name></action><action><name>GetPositionInfo</name></action><action><name>GetMediaInfo</name></action></actionList></scpd>
    """

    private static let renderingControlSCPD = """
    <?xml version="1.0" encoding="utf-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0"><specVersion><major>1</major><minor>0</minor></specVersion><actionList><action><name>GetVolume</name></action><action><name>SetVolume</name></action><action><name>GetMute</name></action><action><name>SetMute</name></action></actionList></scpd>
    """

    private static let connectionManagerSCPD = """
    <?xml version="1.0" encoding="utf-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0"><specVersion><major>1</major><minor>0</minor></specVersion><actionList><action><name>GetProtocolInfo</name></action></actionList></scpd>
    """
}
