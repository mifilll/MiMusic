import AVFoundation
import Combine
import Foundation
import SwiftUI

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [MusicPlaylist] = []
    @Published var searchText = ""
    @Published private(set) var lastImportSummary: String?
    @Published private(set) var lastLibraryImportSummary: String?
    @Published private(set) var recentTracks: [Track] = []
    @Published private(set) var artistProfiles: [String: ArtistProfile] = [:]

    private let audioDirectory: URL
    private let artworkDirectory: URL
    private let playlistArtworkDirectory: URL
    private let manifestURL: URL
    private let playlistsURL: URL
    private let recentURL: URL
    private let artistProfilesURL: URL
    private let artistArtworkDirectory: URL
    private var recentTrackIDs: [UUID] = []
    private var pendingListeningSeconds: TimeInterval = 0

    init() {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        audioDirectory = support.appendingPathComponent("Audio", isDirectory: true)
        artworkDirectory = support.appendingPathComponent("Artwork", isDirectory: true)
        playlistArtworkDirectory = support.appendingPathComponent("PlaylistArtwork", isDirectory: true)
        manifestURL = support.appendingPathComponent("library.json")
        playlistsURL = support.appendingPathComponent("playlists.json")
        recentURL = support.appendingPathComponent("recently-played.json")
        artistProfilesURL = support.appendingPathComponent("artist-profiles.json")
        artistArtworkDirectory = support.appendingPathComponent("ArtistArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: playlistArtworkDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: artistArtworkDirectory, withIntermediateDirectories: true)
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

    var favoriteTracks: [Track] { tracks.filter(\.isFavorite) }

    var artists: [String] {
        Array(Set(tracks.flatMap(artistNames(for:)))).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var albums: [String] {
        Array(Set(tracks.map(\.album).filter {
            !$0.isEmpty && $0 != "Unknown Album"
        })).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    func tracks(byArtist artist: String) -> [Track] {
        tracks.filter { artistNames(for: $0).contains {
            $0.localizedCaseInsensitiveCompare(artist) == .orderedSame
        }}
    }

    func tracks(inAlbum album: String) -> [Track] {
        tracks.filter { $0.album.localizedCaseInsensitiveCompare(album) == .orderedSame }
    }

    private func artistNames(for track: Track) -> [String] {
        var value = track.artist
        for separator in [" feat. ", " feat ", " ft. ", " ft ", " featuring ", " & ", " and "] {
            value = value.replacingOccurrences(of: separator, with: ",", options: .caseInsensitive)
        }
        return value.components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "Unknown Artist" }
    }

    func playlistArtworkURL(for playlist: MusicPlaylist) -> URL? {
        guard let name = playlist.artworkFileName else { return nil }
        let url = playlistArtworkDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func updatePlaylist(_ playlist: MusicPlaylist, name: String, author: String, artworkData: Data? = nil, clearArtwork: Bool = false) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        playlists[index].name = cleanName
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        playlists[index].author = cleanAuthor.isEmpty ? nil : cleanAuthor

        if let artworkData {
            let fileName = "\(playlist.id.uuidString).jpg"
            let destination = playlistArtworkDirectory.appendingPathComponent(fileName)
            do {
                try artworkData.write(to: destination, options: .atomic)
                playlists[index].artworkFileName = fileName
            } catch {
                print("Playlist artwork save failed for \(playlist.id): \(error)")
                return
            }
        } else if clearArtwork {
            if let oldArtwork = playlistArtworkURL(for: playlists[index]) {
                try? FileManager.default.removeItem(at: oldArtwork)
            }
            playlists[index].artworkFileName = nil
        }
        savePlaylists()
    }

    func tracks(in playlist: MusicPlaylist) -> [Track] {
        playlist.trackIDs.compactMap { id in tracks.first(where: { $0.id == id }) }
    }

    func fileURL(for track: Track) -> URL {
        audioDirectory.appendingPathComponent(track.fileName)
    }

    func artworkURL(for track: Track) -> URL? {
        guard let name = track.artworkFileName else { return nil }
        let url = artworkDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func importFiles(_ urls: [URL]) {
        let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "mp4"]
        var imported = 0
        var skipped = 0

        for source in urls {
            guard supportedExtensions.contains(source.pathExtension.lowercased()) else {
                skipped += 1
                continue
            }

            let hasAccess = source.startAccessingSecurityScopedResource()
            defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
            let destinationName = UUID().uuidString + "-" + source.lastPathComponent
            let destination = audioDirectory.appendingPathComponent(destinationName)
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                let track = Track(title: source.deletingPathExtension().lastPathComponent, fileName: destinationName)
                tracks.append(track)
                imported += 1
                Task { await enrichMetadata(for: track.id, at: destination) }
            } catch {
                skipped += 1
                print("Import failed for \(source.lastPathComponent): \(error)")
            }
        }

        save()
        if imported == 0 && skipped == 0 {
            lastImportSummary = "Не выбраны файлы для импорта."
        } else if skipped == 0 {
            lastImportSummary = "Добавлено треков: \(imported)."
        } else {
            lastImportSummary = "Добавлено: \(imported). Пропущено: \(skipped). Поддерживаются MP3, M4A, AAC, WAV, AIFF, CAF и FLAC."
        }
    }

    func clearImportSummary() { lastImportSummary = nil }
    func clearLibraryImportSummary() { lastLibraryImportSummary = nil }
    private func enrichMetadata(for id: UUID, at url: URL) async {
        let asset = AVURLAsset(url: url)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let title = metadata.first(where: { $0.commonKey?.rawValue == "title" })?.stringValue
        let artist = metadata.first(where: { $0.commonKey?.rawValue == "artist" })?.stringValue
        let album = metadata.first(where: { $0.commonKey?.rawValue == "albumName" })?.stringValue
        let artworkData = metadata.first(where: { $0.commonKey?.rawValue == "artwork" })?.dataValue
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        if let title, !title.isEmpty { tracks[index].title = title }
        if let artist, !artist.isEmpty { tracks[index].artist = artist }
        if let album, !album.isEmpty { tracks[index].album = album }
        if duration.isFinite && duration > 0 { tracks[index].duration = duration }
        if tracks[index].artworkFileName == nil, let artworkData, !artworkData.isEmpty {
            let name = "\(id.uuidString).artwork"
            let destination = artworkDirectory.appendingPathComponent(name)
            do {
                try artworkData.write(to: destination, options: .atomic)
                tracks[index].artworkFileName = name
            } catch {
                print("Artwork extraction failed for \(id): \(error)")
            }
        }
        save()
    }

    func recordPlayback(_ track: Track) {
        guard tracks.contains(where: { $0.id == track.id }) else { return }
        for artist in artistNames(for: track) {
            var profile = artistProfiles[artistProfileKey(artist)] ?? ArtistProfile()
            profile.playCount += 1
            artistProfiles[artistProfileKey(artist)] = profile
        }
        saveArtistProfiles()
        recentTrackIDs.removeAll { $0 == track.id }
        recentTrackIDs.insert(track.id, at: 0)
        recentTrackIDs = Array(recentTrackIDs.prefix(50))
        refreshRecentTracks()
        saveRecentTracks()
    }

    func artistProfile(for artist: String) -> ArtistProfile {
        artistProfiles[artistProfileKey(artist)] ?? ArtistProfile()
    }

    func artistArtworkURL(for artist: String) -> URL? {
        guard let name = artistProfile(for: artist).artworkFileName else { return nil }
        let url = artistArtworkDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func updateArtistArtwork(for artist: String, imageData: Data?) {
        let key = artistProfileKey(artist)
        var profile = artistProfiles[key] ?? ArtistProfile()
        let fileName = UUID().uuidString + ".jpg"
        let destination = artistArtworkDirectory.appendingPathComponent(fileName)
        if let imageData {
            do {
                try imageData.write(to: destination, options: .atomic)
                if let oldName = profile.artworkFileName {
                    try? FileManager.default.removeItem(at: artistArtworkDirectory.appendingPathComponent(oldName))
                }
                profile.artworkFileName = fileName
            } catch {
                print("Artist artwork save failed for \(artist): \(error)")
                return
            }
        } else {
            if let oldName = profile.artworkFileName {
                try? FileManager.default.removeItem(at: artistArtworkDirectory.appendingPathComponent(oldName))
            }
            profile.artworkFileName = nil
        }
        artistProfiles[key] = profile
        saveArtistProfiles()
    }

    func recordListening(_ track: Track, seconds: TimeInterval) {
        guard seconds.isFinite, seconds > 0, seconds <= 2.5,
              tracks.contains(where: { $0.id == track.id }) else { return }
        let artists = artistNames(for: track)
        guard !artists.isEmpty else { return }
        for artist in artists {
            let key = artistProfileKey(artist)
            var profile = artistProfiles[key] ?? ArtistProfile()
            profile.listenedSeconds += seconds
            artistProfiles[key] = profile
        }
        pendingListeningSeconds += seconds
        if pendingListeningSeconds >= 10 {
            pendingListeningSeconds = 0
            saveArtistProfiles()
        }
    }

    private func artistProfileKey(_ artist: String) -> String {
        artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func saveArtistProfiles() {
        guard let data = try? JSONEncoder().encode(artistProfiles) else { return }
        try? data.write(to: artistProfilesURL, options: .atomic)
    }

    private func refreshRecentTracks() {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        recentTracks = recentTrackIDs.compactMap { byID[$0] }
    }

    private func saveRecentTracks() {
        guard let data = try? JSONEncoder().encode(recentTrackIDs) else { return }
        try? data.write(to: recentURL, options: .atomic)
    }

    func updateArtwork(for track: Track, imageData: Data?) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        let fileName = "\(track.id.uuidString).jpg"
        let destination = artworkDirectory.appendingPathComponent(fileName)

        if let imageData {
            do {
                try imageData.write(to: destination, options: .atomic)
                tracks[index].artworkFileName = fileName
            } catch {
                print("Artwork save failed for \(track.id): \(error)")
                return
            }
        } else {
            if let oldArtwork = artworkURL(for: tracks[index]) {
                try? FileManager.default.removeItem(at: oldArtwork)
            }
            tracks[index].artworkFileName = nil
        }
        save()
    }

    func updateMetadata(for track: Track, title: String, artist: String, album: String) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        tracks[index].title = cleanTitle
        tracks[index].artist = cleanArtist.isEmpty ? "Unknown Artist" : cleanArtist
        tracks[index].album = cleanAlbum.isEmpty ? "Unknown Album" : cleanAlbum
        save()
    }

    func toggleFavorite(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index].isFavorite.toggle()
        save()
    }

    func delete(_ track: Track) {
        try? FileManager.default.removeItem(at: fileURL(for: track))
        if let artwork = artworkURL(for: track) { try? FileManager.default.removeItem(at: artwork) }
        tracks.removeAll { $0.id == track.id }
        recentTrackIDs.removeAll { $0 == track.id }
        refreshRecentTracks()
        saveRecentTracks()
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == track.id }
        }
        save()
        savePlaylists()
    }

    func createPlaylist(name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        playlists.append(MusicPlaylist(name: cleaned))
        savePlaylists()
    }

    func add(_ track: Track, to playlist: MusicPlaylist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }),
              !playlists[index].trackIDs.contains(track.id) else { return }
        playlists[index].trackIDs.append(track.id)
        savePlaylists()
    }

    func remove(_ track: Track, from playlist: MusicPlaylist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].trackIDs.removeAll { $0 == track.id }
        savePlaylists()
    }

    func delete(_ playlist: MusicPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        savePlaylists()
    }

    func exportLibrary() -> URL? {
        let export = LibraryExport(tracks: tracks, playlists: playlists)
        guard let data = try? JSONEncoder.pretty.encode(export) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MiMusic-Library.json")
        do { try data.write(to: url, options: .atomic); return url }
        catch { return nil }
    }

    func importLibrary(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let export = try? JSONDecoder().decode(LibraryExport.self, from: data) else {
            lastLibraryImportSummary = "Не удалось прочитать резервную копию. Проверь, что выбран корректный JSON-файл MiMusic."
            return
        }

        // A manifest restores metadata and playlists; audio files must be imported separately.
        var knownTrackIDs = Set(tracks.map(\.id))
        var restoredTracks = 0
        var missingAudio = 0
        for track in export.tracks where knownTrackIDs.insert(track.id).inserted {
            guard FileManager.default.fileExists(atPath: fileURL(for: track).path) else {
                missingAudio += 1
                continue
            }
            tracks.append(track)
            restoredTracks += 1
        }

        let knownPlaylistIDs = Set(playlists.map(\.id))
        var restoredPlaylists = 0
        for importedPlaylist in export.playlists where !knownPlaylistIDs.contains(importedPlaylist.id) {
            var playlist = importedPlaylist
            playlist.trackIDs = playlist.trackIDs.filter { knownTrackIDs.contains($0) }
            playlists.append(playlist)
            restoredPlaylists += 1
        }

        save()
        savePlaylists()
        var summary = "Восстановлено треков: \(restoredTracks), плейлистов: \(restoredPlaylists)."
        if missingAudio > 0 {
            summary += " Пропущено треков без локальных аудиофайлов: \(missingAudio). Сначала импортируй сами аудиофайлы."
        }
        lastLibraryImportSummary = summary
    }

    private func load() {
        if let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode([Track].self, from: data) {
            tracks = decoded.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
        }
        if let data = try? Data(contentsOf: playlistsURL),
           let decoded = try? JSONDecoder().decode([MusicPlaylist].self, from: data) {
            playlists = decoded
        }
        if let data = try? Data(contentsOf: recentURL),
           let decoded = try? JSONDecoder().decode([UUID].self, from: data) {
            recentTrackIDs = decoded
        }
        recentTrackIDs = recentTrackIDs.filter { id in tracks.contains(where: { $0.id == id }) }
        if let data = try? Data(contentsOf: artistProfilesURL),
           let decoded = try? JSONDecoder().decode([String: ArtistProfile].self, from: data) {
            artistProfiles = decoded
        }
        refreshRecentTracks()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    private func savePlaylists() {
        guard let data = try? JSONEncoder().encode(playlists) else { return }
        try? data.write(to: playlistsURL, options: .atomic)
    }
}

private struct LibraryExport: Codable {
    var tracks: [Track]
    var playlists: [MusicPlaylist]
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

struct ArtistProfile: Codable, Hashable {
    var playCount: Int = 0
    var listenedSeconds: TimeInterval = 0
    var artworkFileName: String? = nil
}
