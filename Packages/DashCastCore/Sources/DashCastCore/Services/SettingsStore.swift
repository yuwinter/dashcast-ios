import Foundation

/// 全局设置存储，支持通过 App Group 在主 App 与 BroadcastExtension 之间实时共享配置
public final class SettingsStore: @unchecked Sendable {
    private static let settingsKey = "dashcast.settings.v1"

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public private(set) var settings: DashCastSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(DashCastSettings.self, from: data) {
            self.settings = decoded
        } else {
            let initial = DashCastSettings()
            self.settings = initial
            if let data = try? JSONEncoder().encode(initial) {
                defaults.set(data, forKey: Self.settingsKey)
            }
        }
    }

    public convenience init(appGroupIdentifier: String) {
        let shared = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
        self.init(defaults: shared)
    }

    public func update(_ transform: (inout DashCastSettings) -> Void) {
        var copy = settings
        transform(&copy)
        copy.audioVideoSyncOffsetSeconds = DashCastSettings.clampSyncOffset(copy.audioVideoSyncOffsetSeconds)
        copy.frameCaptureFPS = min(max(copy.frameCaptureFPS, 5), 30)
        if copy.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.deviceName = DashCastSettings.generateDefaultDeviceName()
        }
        settings = copy
        if let data = try? encoder.encode(copy) {
            defaults.set(data, forKey: Self.settingsKey)
        }
    }

    public func reloadFromStorage() -> DashCastSettings {
        if let data = defaults.data(forKey: Self.settingsKey),
           let decoded = try? decoder.decode(DashCastSettings.self, from: data) {
            settings = decoded
        }
        return settings
    }
}
