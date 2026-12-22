import Foundation

/// 管理内置「央视频」频道目录与自定义「M3U 直播源」频道及收藏、上下台切换
public final class ChannelCatalogStore: @unchecked Sendable {
    private enum Keys {
        static let yangshipinChannels = "dashcast.tv.yangshipin.channels.v1"
        static let m3uChannels = "dashcast.tv.m3u.channels.v1"
        static let m3uSubscriptions = "dashcast.tv.m3u.subscriptions.v1"
        static let favorites = "dashcast.tv.favorites.v1"
        static let selectedMode = "dashcast.tv.selectedMode.v1"
        static let selectedYangshipinID = "dashcast.tv.selectedYangshipinID.v1"
        static let selectedM3UID = "dashcast.tv.selectedM3UID.v1"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public private(set) var yangshipinChannels: [TVChannel]
    public private(set) var m3uChannels: [TVChannel]
    public private(set) var subscriptions: [M3USourceSubscription]
    public private(set) var favoriteChannelIDs: Set<String>
    public private(set) var selectedMode: TVSourceMode
    public private(set) var selectedYangshipinChannelID: String?
    public private(set) var selectedM3UChannelID: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedYsp: [TVChannel]? = defaults.data(forKey: Keys.yangshipinChannels)
            .flatMap { try? JSONDecoder().decode([TVChannel].self, from: $0) }
        self.yangshipinChannels = (loadedYsp?.isEmpty == false) ? loadedYsp! : Self.defaultYangshipinChannels

        self.m3uChannels = defaults.data(forKey: Keys.m3uChannels)
            .flatMap { try? JSONDecoder().decode([TVChannel].self, from: $0) } ?? []

        self.subscriptions = defaults.data(forKey: Keys.m3uSubscriptions)
            .flatMap { try? JSONDecoder().decode([M3USourceSubscription].self, from: $0) } ?? []

        let favArray = defaults.stringArray(forKey: Keys.favorites) ?? []
        self.favoriteChannelIDs = Set(favArray)

        if let rawMode = defaults.string(forKey: Keys.selectedMode),
           let mode = TVSourceMode(rawValue: rawMode) {
            self.selectedMode = mode
        } else {
            self.selectedMode = .yangshipin
        }

        self.selectedYangshipinChannelID = defaults.string(forKey: Keys.selectedYangshipinID)
            ?? self.yangshipinChannels.first?.id
        self.selectedM3UChannelID = defaults.string(forKey: Keys.selectedM3UID)
            ?? self.m3uChannels.first?.id
    }

    /// 内置开箱即用的央视频官方频道目录（含四川卫视、央视系列及各大主流卫视）
    public static let defaultYangshipinChannels: [TVChannel] = [
        // 热门卫视（默认首项为四川卫视，与参考界面保持一致）
        TVChannel(id: "ysp-sichuan", name: "四川卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002516"),
        TVChannel(id: "ysp-hunan", name: "湖南卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002475"),
        TVChannel(id: "ysp-zhejiang", name: "浙江卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002520"),
        TVChannel(id: "ysp-jiangsu", name: "江苏卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002521"),
        TVChannel(id: "ysp-dongfang", name: "东方卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002483"),
        TVChannel(id: "ysp-beijing", name: "北京卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002309"),
        TVChannel(id: "ysp-guangdong", name: "广东卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002485"),
        TVChannel(id: "ysp-shenzhen", name: "深圳卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002481"),
        TVChannel(id: "ysp-chongqing", name: "重庆卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002531"),
        TVChannel(id: "ysp-hubei", name: "湖北卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002508"),
        TVChannel(id: "ysp-henan", name: "河南卫视", group: "热门卫视", sourceMode: .yangshipin, yangshipinPID: "600002525"),

        // 央视频道
        TVChannel(id: "ysp-cctv1", name: "CCTV-1 综合", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001859"),
        TVChannel(id: "ysp-cctv2", name: "CCTV-2 财经", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001800"),
        TVChannel(id: "ysp-cctv3", name: "CCTV-3 综艺", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001801"),
        TVChannel(id: "ysp-cctv4", name: "CCTV-4 中文国际", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001814"),
        TVChannel(id: "ysp-cctv5", name: "CCTV-5 体育", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001818"),
        TVChannel(id: "ysp-cctv5p", name: "CCTV-5+ 体育赛事", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001817"),
        TVChannel(id: "ysp-cctv6", name: "CCTV-6 电影", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600108442"),
        TVChannel(id: "ysp-cctv7", name: "CCTV-7 国防军事", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600004092"),
        TVChannel(id: "ysp-cctv8", name: "CCTV-8 电视剧", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001803"),
        TVChannel(id: "ysp-cctv9", name: "CCTV-9 纪录", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600004078"),
        TVChannel(id: "ysp-cctv10", name: "CCTV-10 科教", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001805"),
        TVChannel(id: "ysp-cctv12", name: "CCTV-12 社会与法", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001807"),
        TVChannel(id: "ysp-cctv13", name: "CCTV-13 新闻", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001811"),
        TVChannel(id: "ysp-cctv14", name: "CCTV-14 少儿", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001809"),
        TVChannel(id: "ysp-cctv15", name: "CCTV-15 音乐", group: "央视频道", sourceMode: .yangshipin, yangshipinPID: "600001815")
    ]

    public func channels(for mode: TVSourceMode) -> [TVChannel] {
        switch mode {
        case .yangshipin: return yangshipinChannels
        case .m3u: return m3uChannels
        }
    }

    public var activeChannels: [TVChannel] {
        channels(for: selectedMode)
    }

    public var currentChannel: TVChannel? {
        let list = activeChannels
        let selectedID = selectedMode == .yangshipin ? selectedYangshipinChannelID : selectedM3UChannelID
        if let selectedID, let match = list.first(where: { $0.id == selectedID }) {
            return match
        }
        return list.first
    }

    public func setMode(_ mode: TVSourceMode) {
        selectedMode = mode
        defaults.set(mode.rawValue, forKey: Keys.selectedMode)
    }

    public func selectChannel(_ channel: TVChannel) {
        if channel.sourceMode != selectedMode {
            setMode(channel.sourceMode)
        }
        switch channel.sourceMode {
        case .yangshipin:
            selectedYangshipinChannelID = channel.id
            defaults.set(channel.id, forKey: Keys.selectedYangshipinID)
        case .m3u:
            selectedM3UChannelID = channel.id
            defaults.set(channel.id, forKey: Keys.selectedM3UID)
        }
    }

    /// 切换到下一个台（循环，支持跳过已探测失效的频道）
    @discardableResult
    public func nextChannel(excludingIDs: Set<String> = []) -> TVChannel? {
        let list = activeChannels.filter { !excludingIDs.contains($0.id) }
        guard !list.isEmpty else { return nil }
        guard let current = currentChannel,
              let idx = list.firstIndex(where: { $0.id == current.id }) else {
            let first = list[0]
            selectChannel(first)
            return first
        }
        let next = list[(idx + 1) % list.count]
        selectChannel(next)
        return next
    }

    /// 切换到上一个台（循环，支持跳过已探测失效的频道）
    @discardableResult
    public func previousChannel(excludingIDs: Set<String> = []) -> TVChannel? {
        let list = activeChannels.filter { !excludingIDs.contains($0.id) }
        guard !list.isEmpty else { return nil }
        guard let current = currentChannel,
              let idx = list.firstIndex(where: { $0.id == current.id }) else {
            let last = list[list.count - 1]
            selectChannel(last)
            return last
        }
        let prev = list[(idx - 1 + list.count) % list.count]
        selectChannel(prev)
        return prev
    }

    /// 导入 M3U 内容（可覆盖或合并）
    @discardableResult
    public func importM3UContent(
        _ content: String,
        sourceName: String,
        sourceURL: String? = nil,
        isLocalImport: Bool = false,
        replaceExisting: Bool = true,
        userAgent: String? = nil,
        referer: String? = nil
    ) -> M3UParser.ParseResult {
        let parsed = M3UParser.parse(
            content,
            defaultGroup: sourceName.isEmpty ? "直播源" : sourceName,
            fallbackUserAgent: userAgent,
            fallbackReferer: referer
        )

        if replaceExisting {
            m3uChannels = parsed.channels
        } else {
            var existingIDs = Set(m3uChannels.map(\.id))
            for ch in parsed.channels where existingIDs.insert(ch.id).inserted {
                m3uChannels.append(ch)
            }
        }

        let subscription = M3USourceSubscription(
            name: sourceName.isEmpty ? "M3U 直播源" : sourceName,
            sourceURL: sourceURL,
            isLocalImport: isLocalImport,
            updatedAt: Date(),
            channelCount: parsed.channels.count,
            userAgent: userAgent,
            referer: referer
        )
        if let sourceURL, let existingIdx = subscriptions.firstIndex(where: { $0.sourceURL == sourceURL }) {
            subscriptions[existingIdx] = subscription
        } else {
            subscriptions.insert(subscription, at: 0)
        }

        if selectedM3UChannelID == nil || !m3uChannels.contains(where: { $0.id == selectedM3UChannelID }) {
            selectedM3UChannelID = m3uChannels.first?.id
            if let id = selectedM3UChannelID {
                defaults.set(id, forKey: Keys.selectedM3UID)
            }
        }

        persistM3U()
        return parsed
    }

    /// 为央视频或 M3U 频道更新 PID / 自定义直链（方便用户未来热修）
    public func updateChannel(_ updated: TVChannel) {
        switch updated.sourceMode {
        case .yangshipin:
            if let idx = yangshipinChannels.firstIndex(where: { $0.id == updated.id }) {
                yangshipinChannels[idx] = updated
            } else {
                yangshipinChannels.append(updated)
            }
            persistYangshipin()
        case .m3u:
            if let idx = m3uChannels.firstIndex(where: { $0.id == updated.id }) {
                m3uChannels[idx] = updated
            } else {
                m3uChannels.append(updated)
            }
            persistM3U()
        }
    }

    public func toggleFavorite(channelID: String) {
        if favoriteChannelIDs.contains(channelID) {
            favoriteChannelIDs.remove(channelID)
        } else {
            favoriteChannelIDs.insert(channelID)
        }
        defaults.set(Array(favoriteChannelIDs), forKey: Keys.favorites)
    }

    public func isFavorite(channelID: String) -> Bool {
        favoriteChannelIDs.contains(channelID)
    }

    public func groups(for mode: TVSourceMode) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for ch in channels(for: mode) where seen.insert(ch.group).inserted {
            ordered.append(ch.group)
        }
        return ordered
    }

    public func removeSubscription(id: String) {
        subscriptions.removeAll { $0.id == id }
        persistM3U()
    }

    public func clearM3UChannels() {
        m3uChannels = []
        subscriptions = []
        selectedM3UChannelID = nil
        defaults.removeObject(forKey: Keys.selectedM3UID)
        persistM3U()
    }

    public func resetYangshipinDefaults() {
        yangshipinChannels = Self.defaultYangshipinChannels
        selectedYangshipinChannelID = yangshipinChannels.first?.id
        persistYangshipin()
    }

    // MARK: - Persistence

    private func persistYangshipin() {
        if let data = try? encoder.encode(yangshipinChannels) {
            defaults.set(data, forKey: Keys.yangshipinChannels)
        }
    }

    private func persistM3U() {
        if let data = try? encoder.encode(m3uChannels) {
            defaults.set(data, forKey: Keys.m3uChannels)
        }
        if let subData = try? encoder.encode(subscriptions) {
            defaults.set(subData, forKey: Keys.m3uSubscriptions)
        }
    }
}
