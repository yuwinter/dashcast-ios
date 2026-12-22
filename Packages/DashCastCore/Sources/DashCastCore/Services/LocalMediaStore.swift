import Foundation

/// 视频 Tab 子模式：本地视频 / WebDAV 网盘 NAS / DLNA 局域网投屏
public enum VideoLibraryMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case local
    case webdav
    case dlna

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .local: return "本地视频"
        case .webdav: return "WebDAV"
        case .dlna: return "DLNA 投屏"
        }
    }
}

/// 本地视频条目模型
public struct LocalVideoItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// 相对于应用本地视频目录的文件名（避免沙盒 UUID 变化导致绝对路径失效）
    public var fileName: String
    public var fileSizeBytes: Int64
    public var durationSeconds: Double
    public var addedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        fileName: String,
        fileSizeBytes: Int64 = 0,
        durationSeconds: Double = 0,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.durationSeconds = durationSeconds
        self.addedAt = addedAt
    }

    public var formattedFileSize: String {
        guard fileSizeBytes > 0 else { return "" }
        let mb = Double(fileSizeBytes) / (1024.0 * 1024.0)
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.1f MB", mb)
    }
}

/// 断点续播记录（同时支持本地视频与 WebDAV 远程文件）
public struct PlaybackProgressRecord: Codable, Equatable, Sendable {
    public var positionSeconds: Double
    public var durationSeconds: Double
    public var updatedAt: Date

    public init(positionSeconds: Double, durationSeconds: Double, updatedAt: Date = Date()) {
        self.positionSeconds = max(0, positionSeconds)
        self.durationSeconds = max(0, durationSeconds)
        self.updatedAt = updatedAt
    }

    public var progressFraction: Double {
        guard durationSeconds > 1 else { return 0 }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }
}

/// 本地视频库与断点续播持久化仓库
public final class LocalMediaStore: @unchecked Sendable {
    private enum Keys {
        static let items = "dashcast.media.localVideos.v1"
        static let progressMap = "dashcast.media.progressMap.v1"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public private(set) var items: [LocalVideoItem]
    public private(set) var progressMap: [String: PlaybackProgressRecord]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.items = defaults.data(forKey: Keys.items)
            .flatMap { try? JSONDecoder().decode([LocalVideoItem].self, from: $0) } ?? []
        self.progressMap = defaults.data(forKey: Keys.progressMap)
            .flatMap { try? JSONDecoder().decode([String: PlaybackProgressRecord].self, from: $0) } ?? [:]
    }

    public static func mediaDirectoryURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = docs.appendingPathComponent("DashCastVideos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func fileURL(for item: LocalVideoItem) -> URL {
        mediaDirectoryURL().appendingPathComponent(item.fileName)
    }

    @discardableResult
    public func addItem(_ item: LocalVideoItem) -> LocalVideoItem {
        items.insert(item, at: 0)
        persistItems()
        return item
    }

    public func updateDuration(itemID: String, durationSeconds: Double) {
        guard durationSeconds.isFinite && durationSeconds > 0,
              let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].durationSeconds = durationSeconds
        persistItems()
    }

    public func removeItem(id: String, deleteFile: Bool = true) {
        if deleteFile, let item = items.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: Self.fileURL(for: item))
        }
        items.removeAll { $0.id == id }
        progressMap.removeValue(forKey: id)
        persistItems()
        persistProgress()
    }

    /// 保存断点续播进度：播放至最后 5 秒或 96% 以上时自动清零（下次从头播放）
    public func saveProgress(mediaKey: String, positionSeconds: Double, durationSeconds: Double) {
        guard positionSeconds.isFinite, durationSeconds.isFinite, durationSeconds > 5 else { return }
        let remaining = durationSeconds - positionSeconds
        if remaining <= 5.0 || (positionSeconds / durationSeconds) >= 0.96 {
            progressMap.removeValue(forKey: mediaKey)
        } else if positionSeconds >= 3.0 {
            progressMap[mediaKey] = PlaybackProgressRecord(
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds
            )
        }
        persistProgress()
    }

    public func resumePosition(for mediaKey: String) -> Double {
        progressMap[mediaKey]?.positionSeconds ?? 0
    }

    public func progressRecord(for mediaKey: String) -> PlaybackProgressRecord? {
        progressMap[mediaKey]
    }

    public func clearProgress(for mediaKey: String) {
        progressMap.removeValue(forKey: mediaKey)
        persistProgress()
    }

    private func persistItems() {
        if let data = try? encoder.encode(items) {
            defaults.set(data, forKey: Keys.items)
        }
    }

    private func persistProgress() {
        if let data = try? encoder.encode(progressMap) {
            defaults.set(data, forKey: Keys.progressMap)
        }
    }
}
