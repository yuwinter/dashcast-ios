import Foundation
import Testing
@testable import DashCastCore

@Suite("Mirror IPC Protocol & Unix Socket Integration Tests")
struct MirrorIPCIntegrationTests {

    @Test("Frame accumulator handles fragmented, coalesced, and corrupted-prefix byte streams")
    func frameAccumulatorFragmentationAndResync() {
        let sps = Data([0x67, 0x4D, 0x00, 0x1F, 0x9A])
        let pps = Data([0x68, 0xEE, 0x3C, 0x80])
        let paramPayload = MirrorPacket.encodeParameterSets(sps: sps, pps: pps)

        let p1 = MirrorPacket(type: .spsPps, rotationDegrees: 0, width: 1280, height: 720, ptsMicroseconds: 1000, payload: paramPayload)
        let p2 = MirrorPacket(type: .keyFrame, rotationDegrees: 90, width: 1280, height: 720, ptsMicroseconds: 34_333, payload: Data(repeating: 0xAB, count: 4096))
        let p3 = MirrorPacket(type: .deltaFrame, rotationDegrees: 90, width: 1280, height: 720, ptsMicroseconds: 67_666, payload: Data(repeating: 0xCD, count: 512))

        // 注入噪声前缀 + 拼接三个包，再以极小碎片（7 字节/片）喂给解包器
        var stream = Data([0x00, 0xFF, 0x44, 0x43, 0x99])
        stream.append(p1.encode())
        stream.append(p2.encode())
        stream.append(p3.encode())

        let accumulator = MirrorFrameAccumulator()
        var decoded: [MirrorPacket] = []
        var offset = 0
        while offset < stream.count {
            let end = min(offset + 7, stream.count)
            decoded.append(contentsOf: accumulator.append(stream.subdata(in: offset..<end)))
            offset = end
        }

        #expect(decoded == [p1, p2, p3])
        let unpacked = MirrorPacket.decodeParameterSets(decoded[0].payload)
        #expect(unpacked?.sps == sps)
        #expect(unpacked?.pps == pps)
    }

    private final class PacketCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var packets: [MirrorPacket] = []
        private var events: [Bool] = []

        func appendPacket(_ packet: MirrorPacket) {
            lock.withLock { packets.append(packet) }
        }

        func appendEvent(_ connected: Bool) {
            lock.withLock { events.append(connected) }
        }

        var packetCount: Int {
            lock.withLock { packets.count }
        }

        func snapshot() -> ([MirrorPacket], [Bool]) {
            lock.withLock { (packets, events) }
        }
    }

    @Test("Real POSIX AF_UNIX server and client stream multi-packet video frames and recover on reconnect")
    func realUnixSocketEndToEndStreaming() async throws {
        let shortID = String(UUID().uuidString.prefix(8))
        let socketPath = "/tmp/dc_\(shortID).sock"
        defer { unlink(socketPath) }

        let collector = PacketCollector()

        let server = MirrorUnixSocketServer(socketPath: socketPath)
        server.onPacket = { packet in
            collector.appendPacket(packet)
        }
        server.onConnectionStateChanged = { connected in
            collector.appendEvent(connected)
        }

        try server.start()
        defer { server.stop() }

        // 第一次连接：发送 SPS/PPS + 大尺寸关键帧（128KB）+ 方向变化帧
        let client1 = MirrorUnixSocketClient(socketPath: socketPath)
        try client1.connect()

        let spsPps = MirrorPacket(
            type: .spsPps,
            width: 1920,
            height: 1080,
            ptsMicroseconds: 0,
            payload: MirrorPacket.encodeParameterSets(sps: Data([0x67, 0x64, 0x00, 0x28]), pps: Data([0x68, 0xEB, 0xE3, 0xCB]))
        )
        let bigKeyFrame = MirrorPacket(
            type: .keyFrame,
            rotationDegrees: 0,
            width: 1920,
            height: 1080,
            ptsMicroseconds: 33_333,
            payload: Data((0..<(128 * 1024)).map { UInt8($0 & 0xFF) })
        )
        let rotateFrame = MirrorPacket(
            type: .orientation,
            rotationDegrees: 90,
            width: 1080,
            height: 1920,
            ptsMicroseconds: 66_666
        )

        try client1.send(spsPps)
        try client1.send(bigKeyFrame)
        try client1.send(rotateFrame)
        client1.disconnect()

        // 等待服务端接收完首批 3 个包
        for _ in 0..<50 {
            if collector.packetCount >= 3 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        // 第二次连接（模拟停止广播后重新开启）：验证服务端可继续接收
        let client2 = MirrorUnixSocketClient(socketPath: socketPath)
        try client2.connect()
        let deltaAfterReconnect = MirrorPacket(
            type: .deltaFrame,
            rotationDegrees: 270,
            width: 1280,
            height: 720,
            ptsMicroseconds: 100_000,
            payload: Data(repeating: 0x5A, count: 2048)
        )
        try client2.send(deltaAfterReconnect)
        client2.disconnect()

        for _ in 0..<50 {
            if collector.packetCount >= 4 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let (snapshot, events) = collector.snapshot()

        #expect(snapshot.count == 4)
        #expect(snapshot[0] == spsPps)
        #expect(snapshot[1] == bigKeyFrame)
        #expect(snapshot[2] == rotateFrame)
        #expect(snapshot[3] == deltaAfterReconnect)
        #expect(events.contains(true))
    }

    @Test("127.0.0.1 Loopback TCP server and client stream high-bitrate mirror frames without sun_path limits")
    func realLoopbackTCPEndToEndStreaming() async throws {
        let collector = PacketCollector()
        let server = MirrorLoopbackServer(preferredPort: 0)
        server.onPacket = { collector.appendPacket($0) }
        server.onConnectionStateChanged = { collector.appendEvent($0) }

        let boundPort = try server.start()
        defer { server.stop() }
        #expect(boundPort > 0)

        let client = MirrorLoopbackClient(port: boundPort)
        try client.connect()

        let keyFrame = MirrorPacket(
            type: .keyFrame,
            rotationDegrees: 90,
            width: 1920,
            height: 1080,
            ptsMicroseconds: 16_666,
            payload: Data((0..<(200 * 1024)).map { UInt8($0 & 0xFF) })
        )
        try client.send(keyFrame)
        client.disconnect()

        for _ in 0..<50 {
            if collector.packetCount >= 1 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let (packets, events) = collector.snapshot()
        #expect(packets == [keyFrame])
        #expect(events.contains(true))
    }
}
