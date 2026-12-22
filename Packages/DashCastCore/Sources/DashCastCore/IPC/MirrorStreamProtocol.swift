import Foundation

/// ReplayKit 广播扩展 <-> 主 App 镜像视频流二进制帧协议（大端序）
///
/// 固定 24 字节帧头：
/// - [0..<4]   Magic: "DCST" (0x44435354)
/// - [4]       Version: 1
/// - [5]       PacketType
/// - [6..<8]   RotationDegrees (0 / 90 / 180 / 270)
/// - [8..<10]  Width (px)
/// - [10..<12] Height (px)
/// - [12..<20] PresentationTimestampMicroseconds (UInt64)
/// - [20..<24] PayloadLength (UInt32)
public enum MirrorPacketType: UInt8, Sendable, Equatable {
    /// H.264 SPS + PPS 参数集（格式：[2B spsLen][sps][2B ppsLen][pps]）
    case spsPps = 1
    /// H.264 IDR 关键帧（AVCC 4字节长度前缀格式）
    case keyFrame = 2
    /// H.264 非关键帧（AVCC 4字节长度前缀格式）
    case deltaFrame = 3
    /// 设备旋转方向通知
    case orientation = 4
    /// 保活心跳
    case heartbeat = 5
    /// 主动停止广播通知
    case stop = 6
}

public struct MirrorPacket: Equatable, Sendable {
    public static let magic: UInt32 = 0x44435354 // "DCST"
    public static let version: UInt8 = 1
    public static let headerSize: Int = 24
    public static let maxPayloadSize: Int = 8 * 1024 * 1024 // 8 MB 安全上限

    public let type: MirrorPacketType
    public let rotationDegrees: UInt16
    public let width: UInt16
    public let height: UInt16
    public let ptsMicroseconds: UInt64
    public let payload: Data

    public init(
        type: MirrorPacketType,
        rotationDegrees: UInt16 = 0,
        width: UInt16 = 0,
        height: UInt16 = 0,
        ptsMicroseconds: UInt64 = 0,
        payload: Data = Data()
    ) {
        self.type = type
        self.rotationDegrees = rotationDegrees
        self.width = width
        self.height = height
        self.ptsMicroseconds = ptsMicroseconds
        self.payload = payload
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.headerSize + payload.count)
        data.appendBigEndian(Self.magic)
        data.append(Self.version)
        data.append(type.rawValue)
        data.appendBigEndian(rotationDegrees)
        data.appendBigEndian(width)
        data.appendBigEndian(height)
        data.appendBigEndian(ptsMicroseconds)
        data.appendBigEndian(UInt32(payload.count))
        data.append(payload)
        return data
    }

    /// 将 SPS 与 PPS 打包为 `spsPps` 负载
    public static func encodeParameterSets(sps: Data, pps: Data) -> Data {
        var out = Data(capacity: 4 + sps.count + pps.count)
        out.appendBigEndian(UInt16(sps.count))
        out.append(sps)
        out.appendBigEndian(UInt16(pps.count))
        out.append(pps)
        return out
    }

    /// 从 `spsPps` 负载拆解出 SPS 与 PPS
    public static func decodeParameterSets(_ data: Data) -> (sps: Data, pps: Data)? {
        guard data.count >= 4 else { return nil }
        let spsLen = Int(data.readBigEndianUInt16(at: 0))
        guard 2 + spsLen + 2 <= data.count else { return nil }
        let sps = data.subdata(in: 2..<(2 + spsLen))
        let ppsOffset = 2 + spsLen
        let ppsLen = Int(data.readBigEndianUInt16(at: ppsOffset))
        guard ppsOffset + 2 + ppsLen <= data.count else { return nil }
        let pps = data.subdata(in: (ppsOffset + 2)..<(ppsOffset + 2 + ppsLen))
        return (sps, pps)
    }
}

/// 流式分包/粘包解包器，容错半包、多包粘连与异常字节同步恢复
public final class MirrorFrameAccumulator: @unchecked Sendable {
    private var buffer = Data()

    public init() {}

    public func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    public func append(_ chunk: Data) -> [MirrorPacket] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)

        var packets: [MirrorPacket] = []

        while buffer.count >= MirrorPacket.headerSize {
            // 校验 Magic，若不同步则向后滑动查找 "DCST"
            let magic = buffer.readBigEndianUInt32(at: 0)
            if magic != MirrorPacket.magic {
                if let nextMagicOffset = findMagicOffset(in: buffer, startingAt: 1) {
                    buffer.removeSubrange(0..<nextMagicOffset)
                } else {
                    // 保留最后 3 字节以防 Magic 被截断在末尾
                    let keep = min(3, buffer.count)
                    buffer = Data(buffer.suffix(keep))
                    break
                }
                continue
            }

            let version = buffer[4]
            guard version == MirrorPacket.version,
                  let packetType = MirrorPacketType(rawValue: buffer[5]) else {
                buffer.removeFirst()
                continue
            }

            let rotation = buffer.readBigEndianUInt16(at: 6)
            let width = buffer.readBigEndianUInt16(at: 8)
            let height = buffer.readBigEndianUInt16(at: 10)
            let pts = buffer.readBigEndianUInt64(at: 12)
            let payloadLen = Int(buffer.readBigEndianUInt32(at: 20))

            if payloadLen > MirrorPacket.maxPayloadSize {
                // 非法超长帧，丢弃当前魔数重新同步
                buffer.removeSubrange(0..<4)
                continue
            }

            let totalSize = MirrorPacket.headerSize + payloadLen
            guard buffer.count >= totalSize else {
                // 半包，等待后续字节到达
                break
            }

            let payload = payloadLen > 0
                ? buffer.subdata(in: MirrorPacket.headerSize..<totalSize)
                : Data()

            packets.append(MirrorPacket(
                type: packetType,
                rotationDegrees: rotation,
                width: width,
                height: height,
                ptsMicroseconds: pts,
                payload: payload
            ))

            buffer.removeSubrange(0..<totalSize)
        }

        return packets
    }

    private func findMagicOffset(in data: Data, startingAt start: Int) -> Int? {
        guard data.count >= start + 4 else { return nil }
        for idx in start...(data.count - 4) {
            if data[idx] == 0x44 && data[idx + 1] == 0x43 && data[idx + 2] == 0x53 && data[idx + 3] == 0x54 {
                return idx
            }
        }
        return nil
    }
}

// MARK: - Big-Endian Data Helpers

private extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { bytes in
            append(contentsOf: bytes)
        }
    }

    func readBigEndianUInt16(at offset: Int) -> UInt16 {
        let b0 = UInt16(self[startIndex + offset]) << 8
        let b1 = UInt16(self[startIndex + offset + 1])
        return b0 | b1
    }

    func readBigEndianUInt32(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[startIndex + offset]) << 24
        let b1 = UInt32(self[startIndex + offset + 1]) << 16
        let b2 = UInt32(self[startIndex + offset + 2]) << 8
        let b3 = UInt32(self[startIndex + offset + 3])
        return b0 | b1 | b2 | b3
    }

    func readBigEndianUInt64(at offset: Int) -> UInt64 {
        var result: UInt64 = 0
        for i in 0..<8 {
            result = (result << 8) | UInt64(self[startIndex + offset + i])
        }
        return result
    }
}
