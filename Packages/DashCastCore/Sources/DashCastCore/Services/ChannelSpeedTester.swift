import Foundation

/// 单个 M3U 频道测速结果
public struct ChannelProbeResult: Codable, Equatable, Sendable {
    public let channelID: String
    public let isReachable: Bool
    public let latencyMs: Int?
    public let httpStatus: Int?
    public let testedAt: Date

    public init(
        channelID: String,
        isReachable: Bool,
        latencyMs: Int? = nil,
        httpStatus: Int? = nil,
        testedAt: Date = Date()
    ) {
        self.channelID = channelID
        self.isReachable = isReachable
        self.latencyMs = latencyMs
        self.httpStatus = httpStatus
        self.testedAt = testedAt
    }

    public var badgeText: String {
        if isReachable, let ms = latencyMs {
            return "\(ms)ms"
        }
        return "失效"
    }
}

/// M3U 直播源并发测速与死链检测服务
public enum ChannelSpeedTester {
    /// 并发探测一组频道的连通性与首包延迟（限制并发数防止触发 IPTV 服务器限流）
    public static func probeAll(
        channels: [TVChannel],
        maxConcurrency: Int = 6,
        timeoutSeconds: TimeInterval = 4.0,
        session: URLSession = .shared,
        onProgress: (@Sendable (ChannelProbeResult, Int, Int) -> Void)? = nil
    ) async -> [String: ChannelProbeResult] {
        guard !channels.isEmpty else { return [:] }
        let total = channels.count
        let limit = max(1, min(maxConcurrency, total))

        var results: [String: ChannelProbeResult] = [:]
        var nextIndex = 0
        var completed = 0

        await withTaskGroup(of: ChannelProbeResult.self) { group in
            for _ in 0..<limit {
                let ch = channels[nextIndex]
                nextIndex += 1
                group.addTask {
                    await probeSingle(channel: ch, timeoutSeconds: timeoutSeconds, session: session)
                }
            }

            while let result = await group.next() {
                results[result.channelID] = result
                completed += 1
                onProgress?(result, completed, total)

                if nextIndex < total {
                    let ch = channels[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await probeSingle(channel: ch, timeoutSeconds: timeoutSeconds, session: session)
                    }
                }
            }
        }

        return results
    }

    public static func probeSingle(
        channel: TVChannel,
        timeoutSeconds: TimeInterval = 4.0,
        session: URLSession = .shared
    ) async -> ChannelProbeResult {
        guard let url = channel.resolvedStreamURL else {
            return ChannelProbeResult(channelID: channel.id, isReachable: false)
        }

        let start = CFAbsoluteTimeGetCurrent()
        // 优先使用轻量 Range GET（许多 IPTV 服务器不支持 HEAD 但支持 GET 首字节）
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        if let ua = channel.userAgent, !ua.isEmpty {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        if let ref = channel.referer, !ref.isEmpty {
            request.setValue(ref, forHTTPHeaderField: "Referer")
        }

        do {
            let (_, response) = try await session.data(for: request)
            let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0))
            if let http = response as? HTTPURLResponse {
                let ok = (200...399).contains(http.statusCode)
                return ChannelProbeResult(
                    channelID: channel.id,
                    isReachable: ok,
                    latencyMs: ok ? elapsedMs : nil,
                    httpStatus: http.statusCode
                )
            }
            return ChannelProbeResult(channelID: channel.id, isReachable: true, latencyMs: elapsedMs)
        } catch {
            return ChannelProbeResult(channelID: channel.id, isReachable: false)
        }
    }
}
