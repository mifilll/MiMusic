import AVFoundation
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published var searchText = ""

    private let audioDirectory: URL
    private let manifestURL: URL

    init() {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        audioDirectory = support.appendingPathComponent("Audio", isDirectory: true)
        manifestURL = support.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        load()
    }

    var filteredTracks: [Track] {
        guard !searchText.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.artist.localizedCaseInsensitiveContains(searchText) ||
            $0.album.localizedCaseInsensitiveContains(searchText)
        }
    }

    func fileURL(for track: Track) -> URL {
        audioDirectory.appendingPathComponent(track.fileName)
    }

    func importFiles(_ urls: [URL]) {
        for source in urls {
            let hasAccess = source.startAccessingSecurityScopedResource()
            defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
            let destinationName = UUID().uuidString + "-" + source.lastPathComponent
            let destination = audioDirectory.appendingPathComponent(destinationName)
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                let asset = AVURLAsset(url: destination)
                let title = source.deletingPathExtension().lastPathComponent
                let track = Track(
                    title: title, fileName: destinationName
                )
                tracks.append(track)
                Task {
                    let metadata = try? await asset.load(.commonMetadata)
                    let resolvedTitle = metadata?.first(where: { $0.commonKey?.rawValue == "title" })?.stringValue
                    if let resolvedTitle,
                       let index = tracks.firstIndex(where: { $0.id == track.id }) {
                        tracks[index].title = resolvedTitle
                        save()
                    }
                }
            } catch { print("Import failed for \(source.lastPathComponent): \(error)") }
        }
        save()
    }

    func toggleFavorite(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index].isFavorite.toggle()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([Track].self, from: data) else { return }
        tracks = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }
}
