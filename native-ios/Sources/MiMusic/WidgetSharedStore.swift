import Foundation

struct WidgetTrackItem: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let artworkFileName: String?
}

struct WidgetSnapshot: Codable {
    var currentTrack: WidgetTrackItem?
    var favorites: [WidgetTrackItem]
    var isPlaying: Bool
    var updatedAt: Date

    static let empty = WidgetSnapshot(
        currentTrack: nil,
        favorites: [],
        isPlaying: false,
        updatedAt: .now
    )
}

enum WidgetSharedStore {
    static let appGroupIdentifier = "group.com.mifilll.mimusic"
    private static let snapshotKey = "MiMusic.widget.snapshot"

    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupIdentifier)
    }

    static var sharedContainerAvailable: Bool {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) != nil
    }

    static var sharedDefaultsAvailable: Bool {
        sharedDefaults != nil
    }

    static var writeReadCheckPassed: Bool {
        guard sharedContainerAvailable, let defaults = sharedDefaults else { return false }
        let key = "MiMusic.widget.app-group.probe"
        let value = "MiMusic-AppGroup-OK"
        defaults.set(value, forKey: key)
        let passed = defaults.string(forKey: key) == value
        defaults.removeObject(forKey: key)
        return passed
    }

    static func loadSnapshot() -> WidgetSnapshot {
        guard let data = sharedDefaults?.data(forKey: snapshotKey),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }

    static func saveSnapshot(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        sharedDefaults?.set(data, forKey: snapshotKey)
    }

    static func artworkURL(for item: WidgetTrackItem) -> URL? {
        guard let fileName = item.artworkFileName,
              let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: appGroupIdentifier
              ) else { return nil }
        return container
            .appendingPathComponent("WidgetArtwork", isDirectory: true)
            .appendingPathComponent(fileName)
    }
}
