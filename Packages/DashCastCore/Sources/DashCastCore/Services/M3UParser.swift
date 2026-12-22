import Foundation

/// 完整 M3U / M3U8 直播源解析与导出器
public enum M3UParser {
    public struct ParseResult: Equatable, Sendable {
        public let channels: [TVChannel]
        public let skippedLines: Int

        public init(channels: [TVChannel], skippedLines: Int) {
            self.channels = channels
            self.skippedLines = skippedLines
        }
    }

    /// 解析 M3U/M3U8 文本或纯链接列表
    public static func parse(
        _ content: String,
        defaultGroup: String = "自定义直播源",
        fallbackUserAgent: String? = nil,
        fallbackReferer: String? = nil
    ) -> ParseResult {
        let cleaned = content.replacingOccurrences(of: "\u{FEFF}", with: "")
        let rawLines = cleaned.components(separatedBy: .newlines)

        var channels: [TVChannel] = []
        var skipped = 0

        var pendingName: String?
        var pendingGroup: String = defaultGroup
        var pendingLogo: String?
        var pendingTvgID: String?
        var pendingUA: String? = fallbackUserAgent
        var pendingReferer: String? = fallbackReferer
        var seenKeySet: Set<String> = []

        func resetPending() {
            pendingName = nil
            pendingGroup = defaultGroup
            pendingLogo = nil
            pendingTvgID = nil
            pendingUA = fallbackUserAgent
            pendingReferer = fallbackReferer
        }

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTM3U") {
                continue
            }

            if line.hasPrefix("#EXTINF:") {
                let parsed = parseExtInf(line: line, defaultGroup: defaultGroup)
                pendingName = parsed.name
                pendingGroup = parsed.group
                pendingLogo = parsed.logo
                pendingTvgID = parsed.tvgID
                continue
            }

            if line.hasPrefix("#EXTVLCOPT:") {
                let opt = String(line.dropFirst("#EXTVLCOPT:".count))
                if opt.lowercased().hasPrefix("http-user-agent=") {
                    pendingUA = String(opt.dropFirst("http-user-agent=".count))
                } else if opt.lowercased().hasPrefix("http-referrer=") {
                    pendingReferer = String(opt.dropFirst("http-referrer=".count))
                } else if opt.lowercased().hasPrefix("http-referer=") {
                    pendingReferer = String(opt.dropFirst("http-referer=".count))
                }
                continue
            }

            // 兼容中国常见 txt/genre 风格： "央视频道,#genre#"
            if line.contains(",#genre#") {
                let groupName = line.replacingOccurrences(of: ",#genre#", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !groupName.isEmpty {
                    pendingGroup = groupName
                }
                continue
            }

            if line.hasPrefix("#") {
                continue
            }

            // 兼容 "频道名,http://..." 简易直播源格式
            var streamCandidate = line
            var inlineName: String?
            if pendingName == nil, let commaIndex = line.firstIndex(of: ",") {
                let lhs = String(line[..<commaIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                let rhs = String(line[line.index(after: commaIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if isSupportedStreamURL(rhs) && !lhs.isEmpty && !lhs.contains("://") {
                    inlineName = lhs
                    streamCandidate = rhs
                }
            }

            // 处理内联头信息 "http://host/live.m3u8|User-Agent=xxx&Referer=yyy"
            let (cleanURL, inlineUA, inlineRef) = splitInlineHeaders(from: streamCandidate)

            guard isSupportedStreamURL(cleanURL) else {
                skipped += 1
                resetPending()
                continue
            }

            let resolvedName = (pendingName ?? inlineName)
                .flatMap { $0.isEmpty ? nil : $0 }
                ?? deriveNameFromURL(cleanURL, index: channels.count + 1)

            let dedupKey = "\(resolvedName.lowercased())|\(cleanURL)"
            if seenKeySet.insert(dedupKey).inserted {
                let channel = TVChannel(
                    id: stableChannelID(name: resolvedName, url: cleanURL),
                    name: resolvedName,
                    group: pendingGroup.isEmpty ? defaultGroup : pendingGroup,
                    sourceMode: .m3u,
                    streamURL: cleanURL,
                    logoURL: pendingLogo,
                    tvgID: pendingTvgID,
                    userAgent: inlineUA ?? pendingUA,
                    referer: inlineRef ?? pendingReferer
                )
                channels.append(channel)
            }

            resetPending()
        }

        return ParseResult(channels: channels, skippedLines: skipped)
    }

    /// 导出为标准 M3U 文本
    public static func export(channels: [TVChannel]) -> String {
        var lines: [String] = ["#EXTM3U"]
        for channel in channels {
            guard let url = channel.streamURL, !url.isEmpty else { continue }
            var attrs: [String] = []
            if let tvgID = channel.tvgID, !tvgID.isEmpty {
                attrs.append("tvg-id=\"\(escapeAttribute(tvgID))\"")
            }
            if let logo = channel.logoURL, !logo.isEmpty {
                attrs.append("tvg-logo=\"\(escapeAttribute(logo))\"")
            }
            if !channel.group.isEmpty {
                attrs.append("group-title=\"\(escapeAttribute(channel.group))\"")
            }
            let attrPrefix = attrs.isEmpty ? "" : " " + attrs.joined(separator: " ")
            lines.append("#EXTINF:-1\(attrPrefix),\(channel.name)")
            if let ua = channel.userAgent, !ua.isEmpty {
                lines.append("#EXTVLCOPT:http-user-agent=\(ua)")
            }
            if let ref = channel.referer, !ref.isEmpty {
                lines.append("#EXTVLCOPT:http-referrer=\(ref)")
            }
            lines.append(url)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Private Helpers

    private struct ExtInfFields {
        let name: String
        let group: String
        let logo: String?
        let tvgID: String?
    }

    private static func parseExtInf(line: String, defaultGroup: String) -> ExtInfFields {
        // 找到最后一个不在引号内的逗号，逗号后面是频道名称
        var inQuotes = false
        var splitIndex: String.Index?
        for idx in line.indices {
            let ch = line[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                splitIndex = idx
            }
        }

        let headerPart: String
        let titlePart: String
        if let splitIndex {
            headerPart = String(line[..<splitIndex])
            titlePart = String(line[line.index(after: splitIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            headerPart = line
            titlePart = ""
        }

        let attributes = extractAttributes(from: headerPart)
        let group = attributes["group-title"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tvgName = attributes["tvg-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let logo = attributes["tvg-logo"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tvgID = attributes["tvg-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)

        let name = !titlePart.isEmpty ? titlePart : (tvgName ?? "")
        return ExtInfFields(
            name: name,
            group: (group?.isEmpty == false) ? group! : defaultGroup,
            logo: (logo?.isEmpty == false) ? logo : nil,
            tvgID: (tvgID?.isEmpty == false) ? tvgID : nil
        )
    }

    private static func extractAttributes(from header: String) -> [String: String] {
        var result: [String: String] = [:]
        // 匹配 key="value"
        let pattern = #"([a-zA-Z0-9_-]+)\s*=\s*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let nsHeader = header as NSString
        let matches = regex.matches(in: header, range: NSRange(location: 0, length: nsHeader.length))
        for match in matches where match.numberOfRanges == 3 {
            let key = nsHeader.substring(with: match.range(at: 1)).lowercased()
            let value = nsHeader.substring(with: match.range(at: 2))
            result[key] = value
        }
        return result
    }

    private static func splitInlineHeaders(from raw: String) -> (url: String, ua: String?, referer: String?) {
        guard let pipeIdx = raw.firstIndex(of: "|") else {
            return (raw, nil, nil)
        }
        let urlPart = String(raw[..<pipeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        let headerPart = String(raw[raw.index(after: pipeIdx)...])
        var ua: String?
        var referer: String?
        for pair in headerPart.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let k = kv[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let v = kv[1].trimmingCharacters(in: .whitespacesAndNewlines).removingPercentEncoding ?? kv[1]
            if k == "user-agent" {
                ua = v
            } else if k == "referer" || k == "referrer" {
                referer = v
            }
        }
        return (urlPart, ua, referer)
    }

    private static func isSupportedStreamURL(_ candidate: String) -> Bool {
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased() else {
            return false
        }
        let supportedSchemes: Set<String> = ["http", "https", "rtmp", "rtsp", "rtp", "udp"]
        return supportedSchemes.contains(scheme) && (url.host?.isEmpty == false)
    }

    private static func deriveNameFromURL(_ urlString: String, index: Int) -> String {
        if let url = URL(string: urlString) {
            let last = url.deletingPathExtension().lastPathComponent
            if !last.isEmpty && last != "/" {
                return last
            }
        }
        return "频道 \(index)"
    }

    private static func stableChannelID(name: String, url: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in "\(name)|\(url)".utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "m3u-%016llx", hash)
    }

    private static func escapeAttribute(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "'")
    }
}
