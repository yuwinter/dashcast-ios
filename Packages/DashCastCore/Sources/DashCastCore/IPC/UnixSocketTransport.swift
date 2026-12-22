import Foundation
import Darwin

/// App Group 内镜像通道辅助配置（同时支持 127.0.0.1 本地回环 TCP 与短路径 AF_UNIX）
public enum MirrorSocketPaths {
    /// 极短文件名，确保即便使用 AF_UNIX 也不会超出 sockaddr_un.sun_path 的 104 字节限制
    public static let socketFileName = "dc.s"
    public static let defaultLoopbackPort: UInt16 = 39527
    private static let loopbackPortKey = "dashcast.mirror.loopbackPort.v1"

    public static func socketPath(appGroupIdentifier: String) -> String {
        if let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            var path = containerURL.appendingPathComponent(socketFileName).path
            if path.hasPrefix("/private/var/") {
                path = String(path.dropFirst("/private".count))
            }
            return path
        }
        return "/tmp/\(socketFileName)"
    }

    public static func saveActiveLoopbackPort(_ port: UInt16, appGroupIdentifier: String) {
        let defaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
        defaults.set(Int(port), forKey: loopbackPortKey)
    }

    public static func loadActiveLoopbackPort(appGroupIdentifier: String) -> UInt16 {
        let defaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
        let stored = defaults.integer(forKey: loopbackPortKey)
        if stored > 0 && stored <= Int(UInt16.max) {
            return UInt16(stored)
        }
        return defaultLoopbackPort
    }
}

public enum UnixSocketError: Error, Equatable, Sendable {
    case pathTooLong
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case connectFailed(Int32)
    case writeFailed(Int32)
    case notConnected
}

// MARK: - 127.0.0.1 Loopback TCP Transport (真机 & 模拟器零路径限制、100% 兼容 ReplayKit 沙盒)

/// 本地回环 127.0.0.1 TCP 服务端（运行在主 App 中，接收 BroadcastExtension 发来的 H.264 帧流）
public final class MirrorLoopbackServer: @unchecked Sendable {
    public let preferredPort: UInt16
    public private(set) var boundPort: UInt16 = 0

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var clientFD: Int32 = -1
    private var isRunning = false
    private let acceptQueue = DispatchQueue(label: "com.dashcast.mirror.loopback.server", qos: .userInteractive)

    public var onPacket: (@Sendable (MirrorPacket) -> Void)?
    public var onConnectionStateChanged: (@Sendable (Bool) -> Void)?

    public init(preferredPort: UInt16 = MirrorSocketPaths.defaultLoopbackPort) {
        self.preferredPort = preferredPort
    }

    deinit {
        stop()
    }

    @discardableResult
    public func start() throws -> UInt16 {
        lock.lock()
        if isRunning {
            let port = boundPort
            lock.unlock()
            return port
        }
        lock.unlock()

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw UnixSocketError.socketCreationFailed(errno)
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))

        var recvBufSize: Int32 = 512 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &recvBufSize, socklen_t(MemoryLayout<Int32>.size))

        // 优先绑定固定回环端口，若被占用则自动回退到系统分配临时端口
        if !bindLoopback(fd: fd, port: preferredPort) {
            guard bindLoopback(fd: fd, port: 0) else {
                let err = errno
                Darwin.close(fd)
                throw UnixSocketError.bindFailed(err)
            }
        }

        var actualAddr = sockaddr_in()
        var actualLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &actualAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &actualLen)
            }
        }
        let resolvedPort = (nameRes == 0) ? UInt16(bigEndian: actualAddr.sin_port) : preferredPort

        guard Darwin.listen(fd, 4) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw UnixSocketError.listenFailed(err)
        }

        lock.lock()
        listenFD = fd
        boundPort = resolvedPort
        isRunning = true
        lock.unlock()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
        return resolvedPort
    }

    public func stop() {
        lock.lock()
        let wasRunning = isRunning
        isRunning = false
        let lfd = listenFD
        let cfd = clientFD
        listenFD = -1
        clientFD = -1
        boundPort = 0
        lock.unlock()

        if cfd >= 0 {
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
        }
        if lfd >= 0 {
            Darwin.shutdown(lfd, SHUT_RDWR)
            Darwin.close(lfd)
        }
        if wasRunning {
            onConnectionStateChanged?(false)
        }
    }

    private func bindLoopback(fd: Int32, port: UInt16) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(0x7F000001).bigEndian) // 127.0.0.1

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            lock.lock()
            let active = isRunning
            lock.unlock()
            if !active { break }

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

            var yes: Int32 = 1
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))

            lock.lock()
            let previousClient = clientFD
            clientFD = cfd
            lock.unlock()
            if previousClient >= 0 {
                Darwin.shutdown(previousClient, SHUT_RDWR)
                Darwin.close(previousClient)
            }

            onConnectionStateChanged?(true)
            readStreamLoop(clientFD: cfd, onPacket: onPacket)
            onConnectionStateChanged?(false)

            lock.lock()
            if clientFD == cfd {
                clientFD = -1
            }
            lock.unlock()
            Darwin.close(cfd)
        }
    }
}

/// 本地回环 127.0.0.1 TCP 客户端（运行在 BroadcastExtension 中，向主 App 实时推送 H.264 镜像帧）
public final class MirrorLoopbackClient: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private let portProvider: @Sendable () -> UInt16

    public init(port: UInt16) {
        self.portProvider = { port }
    }

    public init(portProvider: @escaping @Sendable () -> UInt16) {
        self.portProvider = portProvider
    }

    deinit {
        disconnect()
    }

    public var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fd >= 0
    }

    public func connect() throws {
        lock.lock()
        if fd >= 0 {
            lock.unlock()
            return
        }
        lock.unlock()

        let port = portProvider()
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard sock >= 0 else {
            throw UnixSocketError.socketCreationFailed(errno)
        }

        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))

        var sendBufSize: Int32 = 512 * 1024
        setsockopt(sock, SOL_SOCKET, SO_SNDBUF, &sendBufSize, socklen_t(MemoryLayout<Int32>.size))

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(0x7F000001).bigEndian) // 127.0.0.1

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(sock, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult == 0 else {
            let err = errno
            Darwin.close(sock)
            throw UnixSocketError.connectFailed(err)
        }

        lock.lock()
        fd = sock
        lock.unlock()
    }

    public func send(_ packet: MirrorPacket) throws {
        try sendRaw(packet.encode())
    }

    public func sendRaw(_ data: Data) throws {
        lock.lock()
        let currentFD = fd
        lock.unlock()

        guard currentFD >= 0 else {
            throw UnixSocketError.notConnected
        }

        do {
            try writeAllBytes(fd: currentFD, data: data)
        } catch {
            disconnect()
            throw error
        }
    }

    public func disconnect() {
        lock.lock()
        let currentFD = fd
        fd = -1
        lock.unlock()

        if currentFD >= 0 {
            Darwin.shutdown(currentFD, SHUT_RDWR)
            Darwin.close(currentFD)
        }
    }
}

// MARK: - POSIX AF_UNIX Transport (保留供短路径场景与兼容测试使用)

public final class MirrorUnixSocketServer: @unchecked Sendable {
    public let socketPath: String

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var clientFD: Int32 = -1
    private var isRunning = false
    private let acceptQueue = DispatchQueue(label: "com.dashcast.mirror.socket.server", qos: .userInteractive)

    public var onPacket: (@Sendable (MirrorPacket) -> Void)?
    public var onConnectionStateChanged: (@Sendable (Bool) -> Void)?

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    deinit {
        stop()
    }

    public func start() throws {
        lock.lock()
        if isRunning {
            lock.unlock()
            return
        }
        lock.unlock()

        var addr = try makeSockAddrUn(path: socketPath)
        unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw UnixSocketError.socketCreationFailed(errno)
        }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var recvBufSize: Int32 = 512 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &recvBufSize, socklen_t(MemoryLayout<Int32>.size))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw UnixSocketError.bindFailed(err)
        }

        guard Darwin.listen(fd, 4) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw UnixSocketError.listenFailed(err)
        }

        lock.lock()
        listenFD = fd
        isRunning = true
        lock.unlock()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
    }

    public func stop() {
        lock.lock()
        let wasRunning = isRunning
        isRunning = false
        let lfd = listenFD
        let cfd = clientFD
        listenFD = -1
        clientFD = -1
        lock.unlock()

        if cfd >= 0 {
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
        }
        if lfd >= 0 {
            Darwin.shutdown(lfd, SHUT_RDWR)
            Darwin.close(lfd)
        }
        if wasRunning {
            unlink(socketPath)
            onConnectionStateChanged?(false)
        }
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            lock.lock()
            let active = isRunning
            lock.unlock()
            if !active { break }

            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
            }
            if cfd < 0 {
                if errno == EINTR { continue }
                break
            }

            var noSigPipe: Int32 = 1
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            lock.lock()
            let previousClient = clientFD
            clientFD = cfd
            lock.unlock()
            if previousClient >= 0 {
                Darwin.shutdown(previousClient, SHUT_RDWR)
                Darwin.close(previousClient)
            }

            onConnectionStateChanged?(true)
            readStreamLoop(clientFD: cfd, onPacket: onPacket)
            onConnectionStateChanged?(false)

            lock.lock()
            if clientFD == cfd {
                clientFD = -1
            }
            lock.unlock()
            Darwin.close(cfd)
        }
    }
}

public final class MirrorUnixSocketClient: @unchecked Sendable {
    public let socketPath: String

    private let lock = NSLock()
    private var fd: Int32 = -1

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    deinit {
        disconnect()
    }

    public var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fd >= 0
    }

    public func connect() throws {
        lock.lock()
        if fd >= 0 {
            lock.unlock()
            return
        }
        lock.unlock()

        var addr = try makeSockAddrUn(path: socketPath)
        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw UnixSocketError.socketCreationFailed(errno)
        }

        var noSigPipe: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var sendBufSize: Int32 = 512 * 1024
        setsockopt(sock, SOL_SOCKET, SO_SNDBUF, &sendBufSize, socklen_t(MemoryLayout<Int32>.size))

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(sock, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            let err = errno
            Darwin.close(sock)
            throw UnixSocketError.connectFailed(err)
        }

        lock.lock()
        fd = sock
        lock.unlock()
    }

    public func send(_ packet: MirrorPacket) throws {
        try sendRaw(packet.encode())
    }

    public func sendRaw(_ data: Data) throws {
        lock.lock()
        let currentFD = fd
        lock.unlock()

        guard currentFD >= 0 else {
            throw UnixSocketError.notConnected
        }

        do {
            try writeAllBytes(fd: currentFD, data: data)
        } catch {
            disconnect()
            throw error
        }
    }

    public func disconnect() {
        lock.lock()
        let currentFD = fd
        fd = -1
        lock.unlock()

        if currentFD >= 0 {
            Darwin.shutdown(currentFD, SHUT_RDWR)
            Darwin.close(currentFD)
        }
    }
}

// MARK: - Shared Stream I/O Helpers

private func readStreamLoop(clientFD: Int32, onPacket: (@Sendable (MirrorPacket) -> Void)?) {
    let accumulator = MirrorFrameAccumulator()
    let chunkSize = 64 * 1024
    var readBuffer = [UInt8](repeating: 0, count: chunkSize)

    while true {
        let bytesRead = readBuffer.withUnsafeMutableBytes { rawBuf in
            Darwin.recv(clientFD, rawBuf.baseAddress, chunkSize, 0)
        }
        if bytesRead > 0 {
            let data = Data(bytes: readBuffer, count: bytesRead)
            let packets = accumulator.append(data)
            for packet in packets {
                onPacket?(packet)
            }
        } else if bytesRead == 0 {
            break
        } else {
            if errno == EINTR { continue }
            break
        }
    }
}

private func writeAllBytes(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { rawBuf in
        guard let base = rawBuf.baseAddress else { return }
        var totalSent = 0
        while totalSent < data.count {
            let sent = Darwin.send(fd, base.advanced(by: totalSent), data.count - totalSent, 0)
            if sent > 0 {
                totalSent += sent
            } else if sent < 0 && errno == EINTR {
                continue
            } else {
                throw UnixSocketError.writeFailed(errno)
            }
        }
    }
}

private func makeSockAddrUn(path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8CString)
    let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard pathBytes.count <= maxPathLen else {
        throw UnixSocketError.pathTooLong
    }
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { dest in
            for i in 0..<pathBytes.count {
                dest[i] = pathBytes[i]
            }
        }
    }
    return addr
}
