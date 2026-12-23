import Foundation
import UIKit
import WidgetKit

@MainActor
enum WidgetSync {
    static func update(player: PlayerEngine, library: LibraryStore) {
        let current = player.currentTrack.map { makeItem($0, library: library) }
        let favorites = library.favoriteTracks.prefix(12).map { makeItem($0, library: library) }
        let snapshot = WidgetSnapshot(
            currentTrack: current,
            favorites: Array(favorites),
            isPlaying: player.isPlaying,
            updatedAt: .now
        )
        WidgetSharedStore.saveSnapshot(snapshot)
        if !WidgetSharedStore.sharedContainerAvailable {
            print("MiMusic widgets: App Group container is unavailable. Check signed app and extension entitlements.")
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func makeItem(_ track: Track, library: LibraryStore) -> WidgetTrackItem {
        let fileName = "\(track.id.uuidString).jpg"
        if let sourceURL = library.artworkURL(for: track),
           let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: WidgetSharedStore.appGroupIdentifier
           ) {
            let directory = container.appendingPathComponent("WidgetArtwork", isDirectory: true)
            let destination = directory.appendingPathComponent(fileName)
            if !FileManager.default.fileExists(atPath: destination.path),
               let image = UIImage(contentsOfFile: sourceURL.path),
               let data = image.jpegData(compressionQuality: 0.88) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: destination, options: .atomic)
            }
            return WidgetTrackItem(
                id: track.id.uuidString,
                title: track.title,
                artist: track.artist,
                artworkFileName: FileManager.default.fileExists(atPath: destination.path) ? fileName : nil
            )
        }
        return WidgetTrackItem(
            id: track.id.uuidString,
            title: track.title,
            artist: track.artist,
            artworkFileName: nil
        )
    }
}
