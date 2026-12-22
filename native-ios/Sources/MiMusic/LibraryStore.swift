import AVFoundation
import Combine
import Foundation
import SwiftUI

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = [] {
        didSet {
            rebuildLibraryIndexes()
            updateFilteredTracks()
        }
    }
    @Published private(set) var filteredTracks: [Track] = []
    @Published private(set) var favoriteTracks: [Track] = []
    @Published private(set) var artists: [String] = []
    @Published private(set) var albums: [String] = []
    @Published private(set) var playlists: [MusicPlaylist] = []
    @Published var searchText = "" {
        didSet { updateFilteredTracks() }
    }
    @Published private(set) var lastImportSummary: String?
    @Published private(set) var lastLibraryImportSummary: String?
    @Published private(set) var recentTracks: [Track] = []
    @Published private(set) var artistProfiles: [String: ArtistProfile] = [:]
    @Published private(set) var isLoading = true
    @Published private(set) var totalListeningSeconds: TimeInterval = UserDefaults.standard.double(forKey: "MiMusic.totalListeningSeconds")

    private let audioDirectory: URL
    private let artworkDirectory: URL
    private let playlistArtworkDirectory: URL
    private let manifestURL: URL
    private let playlistsURL: URL
    private let recentURL: URL
    private let artistProfilesURL: URL
    private let artistArtworkDirectory: URL
    private let persistenceQueue = DispatchQueue(label: "MiMusic.LibraryPersistence", qos: .utility)
    private var recentTrackIDs: [UUID] = []
    private var trackLookup: [UUID: Track] = [:]
    private var trackIndexLookup: [UUID: Int] = [:]
    private var artistTrackLookup: [String: [Track]] = [:]
    private var albumTrackLookup: [String: [Track]] = [:]
    private var pendingListeningSeconds: TimeInterval = 0
    private var pendingListeningByArtist: [String: TimeInterval] = [:]
    private var filteringTask: Task<Void, Never>?
    private var filteringRequestID = UUID()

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
        let manifestURL = self.manifestURL
        let playlistsURL = self.playlistsURL
        let recentURL = self.recentURL
        let artistProfilesURL = self.artistProfilesURL
        let audioDirectory = self.audioDirectory

        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                var loadedTracks: [Track] = []
                var loadedPlaylists: [MusicPlaylist] = []
                var loadedRecentIDs: [UUID] = []
                var loadedProfiles: [String: ArtistProfile] = [:]

                if let data = try? Data(contentsOf: manifestURL),
                   let decoded = try? JSONDecoder().decode([Track].self, from: data) {
                    loadedTracks = decoded.filter {
                        FileManager.default.fileExists(atPath: audioDirectory.appendingPathComponent($0.fileName).path)
                    }
                }
                if let data = try? Data(contentsOf: playlistsURL),
                   let decoded = try? JSONDecoder().decode([MusicPlaylist].self, from: data) {
                    loadedPlaylists = decoded
                }
                if let data = try? Data(contentsOf: recentURL),
                   let decoded = try? JSONDecoder().decode([UUID].self, from: data) {
                    loadedRecentIDs = decoded
                }
                if let data = try? Data(contentsOf: artistProfilesURL),
                   let decoded = try? JSONDecoder().decode([String: ArtistProfile].self, from: data) {
                    loadedProfiles = decoded
                }

                let availableIDs = Set(loadedTracks.map(\.id))
                loadedRecentIDs = loadedRecentIDs.filter { availableIDs.contains($0) }
                return (tracks: loadedTracks, playlists: loadedPlaylists,
                        recentIDs: loadedRecentIDs, profiles: loadedProfiles)
            }.value

            guard let self else { return }
            self.tracks = loaded.tracks
            self.playlists = loaded.playlists
            self.recentTrackIDs = loaded.recentIDs
            self.artistProfiles = loaded.profiles
            if self.totalListeningSeconds == 0 {
                // Older builds stored listening time per artist. Use the largest profile as a
                // conservative one-time migration instead of double-counting collaborations.
                let legacyTotal = loaded.profiles.values.map(\.listenedSeconds).max() ?? 0
                if legacyTotal > 0 {
                    self.totalListeningSeconds = legacyTotal
                    UserDefaults.standard.set(legacyTotal, forKey: "MiMusic.totalListeningSeconds")
                }
            }
            self.refreshRecentTracks()
            self.updateFilteredTracks()
            self.isLoading = false
        }
    }

    private func rebuildLibraryIndexes() {
        trackLookup = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        trackIndexLookup = Dictionary(uniqueKeysWithValues: tracks.enumerated().map { ($0.element.id, $0.offset) })
        favoriteTracks = tracks.filter(\.isFavorite)

        var artistNamesByKey: [String: String] = [:]
        var artistTracksByKey: [String: [Track]] = [:]
        var albumTracksByKey: [String: [Track]] = [:]
        var albumNamesByKey: [String: String] = [:]

        for track in tracks {
            let trackArtists = artistNames(for: track)
            for (key, name) in Dictionary(trackArtists.map { (lookupKey(for: $0), $0) }, uniquingKeysWith: { first, _ in first }) {
                artistNamesByKey[key] = artistNamesByKey[key] ?? name
                artistTracksByKey[key, default: []].append(track)
            }

            let album = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
            if !album.isEmpty && album != "Unknown Album" {
                let key = lookupKey(for: album)
                albumNamesByKey[key] = albumNamesByKey[key] ?? album
                albumTracksByKey[key, default: []].append(track)
            }
        }

        artistTrackLookup = artistTracksByKey
        albumTrackLookup = albumTracksByKey
        artists = artistNamesByKey.values.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        albums = albumNamesByKey.values.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    private func updateFilteredTracks() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trackSnapshot = tracks

        filteringTask?.cancel()
        filteringRequestID = UUID()
        let requestID = filteringRequestID

        guard !query.isEmpty else {
            filteredTracks = trackSnapshot
            return
        }

        // Searching a large local library must not compete with scrolling and
        // animation work on the main thread. Cancel obsolete searches as the
        // query changes, and reject results that no longer match the request.
        filteringTask = Task.detached(priority: .userInitiated) { [weak self] in
            var matches: [Track] = []
            matches.reserveCapacity(trackSnapshot.count / 4)

            for (index, track) in trackSnapshot.enumerated() {
                if index.isMultiple(of: 64), Task.isCancelled { return }
                if track.title.localizedCaseInsensitiveContains(query) ||
                    track.artist.localizedCaseInsensitiveContains(query) ||
                    track.album.localizedCaseInsensitiveContains(query) {
                    matches.append(track)
                }
            }

            guard !Task.isCancelled else { return }
            await self?.applyFilteredTracks(matches, requestID: requestID)
        }
    }

    private func applyFilteredTracks(_ results: [Track], requestID: UUID) {
        guard filteringRequestID == requestID else { return }
        filteredTracks = results
    }

    private func lookupKey(for value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func tracks(byArtist artist: String) -> [Track] {
        artistTrackLookup[lookupKey(for: artist)] ?? []
    }

    func tracks(inAlbum album: String) -> [Track] {
        albumTrackLookup[lookupKey(for: album)] ?? []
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
        return url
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
        playlist.trackIDs.compactMap { trackLookup[$0] }
    }

    func fileURL(for track: Track) -> URL {
        audioDirectory.appendingPathComponent(track.fileName)
    }

    func artworkURL(for track: Track) -> URL? {
        guard let name = track.artworkFileName else { return nil }
        let url = artworkDirectory.appendingPathComponent(name)
        return url
    }

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else {
            lastImportSummary = "Не выбраны файлы для импорта."
            return
        }

        let destinationDirectory = audioDirectory
        Task { @MainActor in
            let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "mp4"]
            let copiedFiles = await Task.detached(priority: .utility) {
                var copied: [(sourceName: String, title: String, fileName: String)] = []
                var skipped = 0

                for source in urls {
                    guard supportedExtensions.contains(source.pathExtension.lowercased()) else {
                        skipped += 1
                        continue
                    }

                    do {
                        let hasAccess = source.startAccessingSecurityScopedResource()
                        defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
                        let fileName = UUID().uuidString + "-" + source.lastPathComponent
                        let destination = destinationDirectory.appendingPathComponent(fileName)
                        try FileManager.default.copyItem(at: source, to: destination)
                        copied.append((
                            sourceName: source.lastPathComponent,
                            title: source.deletingPathExtension().lastPathComponent,
                            fileName: fileName
                        ))
                    } catch {
                        skipped += 1
                        print("Import failed for \(source.lastPathComponent): \(error)")
                    }
                }
                return (copied, skipped)
            }.value

            let importedTracks = copiedFiles.0.map {
                Track(title: $0.title, fileName: $0.fileName)
            }
            if !importedTracks.isEmpty {
                tracks.append(contentsOf: importedTracks)
                save()
                let metadataJobs = importedTracks.map { ($0.id, fileURL(for: $0)) }
                await enrichMetadataBatch(metadataJobs)
            }

            let imported = importedTracks.count
            let skipped = copiedFiles.1
            if skipped == 0 {
                lastImportSummary = "Добавлено треков: \(imported)."
            } else {
                lastImportSummary = "Добавлено: \(imported). Пропущено: \(skipped). Поддерживаются MP3, M4A, AAC, WAV, AIFF, CAF и FLAC."
            }
        }
    }

    private struct ImportedTrackMetadata: Sendable {
        let id: UUID
        let title: String?
        let artist: String?
        let album: String?
        let duration: TimeInterval
        let artworkData: Data?
    }

    private func enrichMetadataBatch(_ jobs: [(UUID, URL)]) async {
        let metadata = await withTaskGroup(of: ImportedTrackMetadata.self) { group in
            var iterator = jobs.makeIterator()
            for _ in 0..<min(3, jobs.count) {
                guard let job = iterator.next() else { break }
                group.addTask {
                    let asset = AVURLAsset(url: job.1)
                    let values = (try? await asset.load(.commonMetadata)) ?? []
                    let duration = (try? await asset.load(.duration).seconds) ?? 0
                    return ImportedTrackMetadata(
                        id: job.0,
                        title: values.first(where: { $0.commonKey?.rawValue == "title" })?.stringValue,
                        artist: values.first(where: { $0.commonKey?.rawValue == "artist" })?.stringValue,
                        album: values.first(where: { $0.commonKey?.rawValue == "albumName" })?.stringValue,
                        duration: duration,
                        artworkData: values.first(where: { $0.commonKey?.rawValue == "artwork" })?.dataValue
                    )
                }
            }

            var results: [ImportedTrackMetadata] = []
            while let result = await group.next() {
                results.append(result)
                if let job = iterator.next() {
                    group.addTask {
                        let asset = AVURLAsset(url: job.1)
                        let values = (try? await asset.load(.commonMetadata)) ?? []
                        let duration = (try? await asset.load(.duration).seconds) ?? 0
                        return ImportedTrackMetadata(
                            id: job.0,
                            title: values.first(where: { $0.commonKey?.rawValue == "title" })?.stringValue,
                            artist: values.first(where: { $0.commonKey?.rawValue == "artist" })?.stringValue,
                            album: values.first(where: { $0.commonKey?.rawValue == "albumName" })?.stringValue,
                            duration: duration,
                            artworkData: values.first(where: { $0.commonKey?.rawValue == "artwork" })?.dataValue
                        )
                    }
                }
            }
            return results
        }

        guard !metadata.isEmpty else { return }
        let existingArtworkIDs = Set(tracks.compactMap { track in
            track.artworkFileName == nil ? nil : track.id
        })
        let artworkCandidates = metadata.compactMap { item -> (UUID, Data)? in
            guard !existingArtworkIDs.contains(item.id),
                  let data = item.artworkData, !data.isEmpty else { return nil }
            return (item.id, data)
        }
        let artworkDirectory = self.artworkDirectory
        let savedArtworkIDs = await Task.detached(priority: .utility) {
            var saved = Set<UUID>()
            for (id, data) in artworkCandidates {
                let destination = artworkDirectory.appendingPathComponent("\(id.uuidString).artwork")
                do {
                    try data.write(to: destination, options: .atomic)
                    saved.insert(id)
                } catch {
                    print("Artwork extraction failed for \(id): \(error)")
                }
            }
            return saved
        }.value

        var updatedTracks = tracks
        var changed = false
        for item in metadata {
            guard let index = trackIndexLookup[item.id] else { continue }
            var track = updatedTracks[index]
            if let title = item.title, !title.isEmpty { track.title = title }
            if let artist = item.artist, !artist.isEmpty { track.artist = artist }
            if let album = item.album, !album.isEmpty { track.album = album }
            if item.duration.isFinite && item.duration > 0 { track.duration = item.duration }
            if savedArtworkIDs.contains(item.id) {
                track.artworkFileName = "\(item.id.uuidString).artwork"
            }
            updatedTracks[index] = track
            changed = true
        }

        if changed {
            tracks = updatedTracks
            save()
        }
    }

    func clearImportSummary() { lastImportSummary = nil }
    func clearLibraryImportSummary() { lastLibraryImportSummary = nil }

    func recordPlayback(_ track: Track) {
        guard trackLookup[track.id] != nil else { return }
        flushListeningStats()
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
        return url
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
        guard seconds.isFinite, seconds > 0, seconds <= 2.5 else { return }

        // Total listening time is independent of whether the audio file has artist tags.
        pendingListeningSeconds += seconds

        for artist in artistNames(for: track) {
            let key = artistProfileKey(artist)
            pendingListeningByArtist[key, default: 0] += seconds
        }

        // Persist frequently so the statistics screen reflects playback without waiting
        // for the app to enter the background or for a long batch to accumulate.
        if pendingListeningSeconds >= 5 {
            flushListeningStats()
        }
    }

    func flushListeningStats() {
        guard pendingListeningSeconds > 0 else { return }
        for (key, seconds) in pendingListeningByArtist {
            var profile = artistProfiles[key] ?? ArtistProfile()
            profile.listenedSeconds += seconds
            artistProfiles[key] = profile
        }
        totalListeningSeconds += pendingListeningSeconds
        UserDefaults.standard.set(totalListeningSeconds, forKey: "MiMusic.totalListeningSeconds")
        pendingListeningByArtist.removeAll(keepingCapacity: true)
        pendingListeningSeconds = 0
        saveArtistProfiles()
    }

    private func artistProfileKey(_ artist: String) -> String {
        artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func saveArtistProfiles() {
        let profiles = artistProfiles
        let destination = artistProfilesURL
        persistenceQueue.async {
            guard let data = try? JSONEncoder().encode(profiles) else { return }
            try? data.write(to: destination, options: .atomic)
        }
    }

    private func refreshRecentTracks() {
        recentTracks = recentTrackIDs.compactMap { trackLookup[$0] }
    }

    private func saveRecentTracks() {
        let trackIDs = recentTrackIDs
        let destination = recentURL
        persistenceQueue.async {
            guard let data = try? JSONEncoder().encode(trackIDs) else { return }
            try? data.write(to: destination, options: .atomic)
        }
    }

    func updateArtwork(for track: Track, imageData: Data?) {
        guard let index = trackIndexLookup[track.id] else { return }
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
        guard let index = trackIndexLookup[track.id] else { return }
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
        guard let index = trackIndexLookup[track.id] else { return }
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
        var restoredTrackValues: [Track] = []
        var restoredTracks = 0
        var missingAudio = 0
        for track in export.tracks where !knownTrackIDs.contains(track.id) {
            guard FileManager.default.fileExists(atPath: fileURL(for: track).path) else {
                missingAudio += 1
                continue
            }
            knownTrackIDs.insert(track.id)
            restoredTrackValues.append(track)
            restoredTracks += 1
        }
        if !restoredTrackValues.isEmpty {
            tracks.append(contentsOf: restoredTrackValues)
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

    /// Imports a bot-generated package additively. Unlike a full backup restore,
    /// this never replaces existing tracks, playlists, favorites, or listening history.
    func importPackage(from url: URL) {
        Task { @MainActor in
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

            let knownIDs = Set(tracks.map(\\.id))
            let audioDirectory = self.audioDirectory
            let artworkDirectory = self.artworkDirectory

            let result = await Task.detached(priority: .utility) {
                struct PackageMarker: Decodable {
                    let format: String
                    let version: Int
                }

                struct PackageResult {
                    let tracks: [Track]
                    let importedFiles: Int
                    let duplicates: Int
                    let missingAudio: Int
                }

                // Keep ZIP parsing bounded. The archive is read as a whole by the
                // current lightweight ZIP reader, so reject unexpectedly large files.
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                      let fileSize = attributes[.size] as? NSNumber,
                      fileSize.intValue > 0,
                      fileSize.intValue <= 512 * 1024 * 1024,
                      let archiveData = try? Data(contentsOf: url),
                      let entries = ZIPStoreArchive.read(archiveData),
                      let markerData = entries["metadata/package.json"],
                      let marker = try? JSONDecoder().decode(PackageMarker.self, from: markerData),
                      marker.format == "mimusic-package", marker.version == 1,
                      let libraryData = entries["metadata/library.json"],
                      let decodedTracks = try? JSONDecoder().decode([Track].self, from: libraryData),
                      !decodedTracks.isEmpty else {
                    return nil as PackageResult?
                }

                func safeFileName(_ value: String) -> String? {
                    guard !value.isEmpty, value != ".", value != "..",
                          !value.contains("/"), !value.contains("\\\\"),
                          !value.contains(":"), !value.hasPrefix(".") else { return nil }
                    return value
                }

                var imported: [Track] = []
                var importedFiles = 0
                var duplicates = 0
                var missingAudio = 0
                var seenIDs = knownIDs

                // Validate all selected entries before writing any user files.
                var prepared: [(track: Track, audio: Data, artwork: Data?, audioName: String, artworkName: String?)] = []
                for track in decodedTracks {
                    guard !seenIDs.contains(track.id) else {
                        duplicates += 1
                        continue
                    }
                    guard let sourceAudioName = safeFileName(track.fileName),
                          let audio = entries["Audio/\\(sourceAudioName)"],
                          !audio.isEmpty else {
                        missingAudio += 1
                        continue
                    }
                    let ext = URL(fileURLWithPath: sourceAudioName).pathExtension.lowercased()
                    guard ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "mp4"].contains(ext),
                          track.duration.isFinite, track.duration >= 0 else {
                        missingAudio += 1
                        continue
                    }

                    var artwork: Data?
                    var artworkName: String?
                    if let sourceArtwork = track.artworkFileName,
                       let safeArtworkName = safeFileName(sourceArtwork),
                       let data = entries["Artwork/\\(safeArtworkName)"], !data.isEmpty {
                        artwork = data
                        let imageExt = URL(fileURLWithPath: safeArtworkName).pathExtension.lowercased()
                        artworkName = "\\(track.id.uuidString).\\(["jpg", "jpeg", "png", "heic", "webp"].contains(imageExt) ? imageExt : "jpg")"
                    }

                    let storedAudioName = "\\(track.id.uuidString)-audio.\\(ext)"
                    prepared.append((track, audio, artwork, storedAudioName, artworkName))
                    seenIDs.insert(track.id)
                }

                // Files receive app-generated names; archive paths are never used as
                // destination paths, preventing traversal and accidental overwrites.
                do {
                    for item in prepared {
                        try item.audio.write(to: audioDirectory.appendingPathComponent(item.audioName), options: .atomic)
                        if let artwork = item.artwork, let artworkName = item.artworkName {
                            try artwork.write(to: artworkDirectory.appendingPathComponent(artworkName), options: .atomic)
                            importedFiles += 1
                        }
                        let restored = Track(
                            id: item.track.id,
                            title: item.track.title,
                            artist: item.track.artist,
                            album: item.track.album,
                            duration: item.track.duration,
                            fileName: item.audioName,
                            artworkFileName: item.artworkName,
                            isFavorite: item.track.isFavorite,
                            dateAdded: item.track.dateAdded
                        )
                        imported.append(restored)
                        importedFiles += 1
                    }
                } catch {
                    // A write failure aborts the import. Already-written files are
                    // removed so the manifest is not left in a partially imported state.
                    for track in imported {
                        try? FileManager.default.removeItem(at: audioDirectory.appendingPathComponent(track.fileName))
                        if let name = track.artworkFileName {
                            try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(name))
                        }
                    }
                    return nil
                }

                return PackageResult(tracks: imported, importedFiles: importedFiles,
                                     duplicates: duplicates, missingAudio: missingAudio)
            }.value

            guard let result else {
                lastLibraryImportSummary = "Не удалось импортировать пакет MiMusic. Проверь ZIP: нужен пакет версии 1 с корректными метаданными и аудиофайлами."
                return
            }

            if !result.tracks.isEmpty {
                tracks.append(contentsOf: result.tracks)
                save()
            }
            lastLibraryImportSummary = "Добавлено треков: \\(result.tracks.count). Дубликатов пропущено: \\(result.duplicates). Без аудио пропущено: \\(result.missingAudio). Файлов сохранено: \\(result.importedFiles). Существующая медиатека сохранена."
        }
    }

    func exportBackup() async -> URL? {
        // Snapshot observable state on the main actor; file IO, encoding and ZIP assembly
        // run on a utility executor so a large library cannot freeze the settings screen.
        let libraryTracks = tracks
        let libraryPlaylists = playlists
        let recentIDs = recentTrackIDs
        let profiles = artistProfiles
        let folders: [(String, URL)] = [
            ("Audio", audioDirectory), ("Artwork", artworkDirectory),
            ("PlaylistArtwork", playlistArtworkDirectory), ("ArtistArtwork", artistArtworkDirectory)
        ]

        return await Task.detached(priority: .utility) {
            var entries: [(String, Data)] = []
            guard let libraryData = try? JSONEncoder.pretty.encode(libraryTracks),
                  let playlistData = try? JSONEncoder.pretty.encode(libraryPlaylists),
                  let recentData = try? JSONEncoder().encode(recentIDs),
                  let artistData = try? JSONEncoder.pretty.encode(profiles) else { return nil }
            entries.append(("metadata/library.json", libraryData))
            entries.append(("metadata/playlists.json", playlistData))
            entries.append(("metadata/recent.json", recentData))
            entries.append(("metadata/artists.json", artistData))

            for (prefix, folder) in folders {
                guard let urls = try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
                ) else { continue }
                for file in urls {
                    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                          let data = try? Data(contentsOf: file) else { continue }
                    entries.append(("\(prefix)/\(file.lastPathComponent)", data))
                }
            }

            guard let archive = ZIPStoreArchive.create(entries) else { return nil }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("MiMusic-Backup-\(Int(Date().timeIntervalSince1970)).zip")
            do { try archive.write(to: url, options: .atomic); return url }
            catch { print("Backup export failed: \(error)"); return nil }
        }.value
    }

    func importBackup(from url: URL) {
        Task { @MainActor in
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

            let audioFolder = audioDirectory
            let destinations: [String: URL] = [
                "Audio": audioDirectory, "Artwork": artworkDirectory,
                "PlaylistArtwork": playlistArtworkDirectory, "ArtistArtwork": artistArtworkDirectory
            ]

            let restored = await Task.detached(priority: .utility) {
                guard let archiveData = try? Data(contentsOf: url),
                      let entries = ZIPStoreArchive.read(archiveData),
                      let libraryData = entries["metadata/library.json"],
                      let decodedTracks = try? JSONDecoder().decode([Track].self, from: libraryData),
                      let playlistData = entries["metadata/playlists.json"],
                      let decodedPlaylists = try? JSONDecoder().decode([MusicPlaylist].self, from: playlistData) else {
                    return nil as (tracks: [Track], playlists: [MusicPlaylist], recentIDs: [UUID], profiles: [String: ArtistProfile], restoredFiles: Int)?
                }

                var restoredFiles = 0
                for (path, data) in entries where !path.hasPrefix("metadata/") {
                    let parts = path.split(separator: "/", omittingEmptySubsequences: true)
                    guard parts.count == 2, let folder = destinations[String(parts[0])] else { continue }
                    let name = String(parts[1])
                    guard name != ".", name != "..", !name.contains("\\"),
                          !name.contains("/") else { continue }
                    let destination = folder.appendingPathComponent(name)
                    do { try data.write(to: destination, options: .atomic); restoredFiles += 1 }
                    catch { print("Backup file restore failed for \(name): \(error)") }
                }

                let validTracks = decodedTracks.filter {
                    FileManager.default.fileExists(atPath: audioFolder.appendingPathComponent($0.fileName).path)
                }
                let availableIDs = Set(validTracks.map(\.id))
                let validPlaylists = decodedPlaylists.map { playlist in
                    var restoredPlaylist = playlist
                    restoredPlaylist.trackIDs = playlist.trackIDs.filter { availableIDs.contains($0) }
                    return restoredPlaylist
                }
                let recentIDs = (entries["metadata/recent.json"].flatMap {
                    try? JSONDecoder().decode([UUID].self, from: $0)
                } ?? []).filter { availableIDs.contains($0) }
                let profiles = entries["metadata/artists.json"].flatMap {
                    try? JSONDecoder().decode([String: ArtistProfile].self, from: $0)
                } ?? [:]

                return (validTracks, validPlaylists, recentIDs, profiles, restoredFiles)
            }.value

            guard let restored else {
                lastLibraryImportSummary = "Не удалось открыть ZIP-копию MiMusic. Архив повреждён или имеет неподдерживаемый формат."
                return
            }

            tracks = restored.tracks
            playlists = restored.playlists
            recentTrackIDs = restored.recentIDs
            artistProfiles = restored.profiles
            save()
            savePlaylists()
            saveRecentTracks()
            saveArtistProfiles()
            refreshRecentTracks()
            lastLibraryImportSummary = "Восстановлено треков: \(tracks.count), плейлистов: \(playlists.count). Файлов и обложек извлечено: \(restored.restoredFiles)."
        }
    }

    private func save() {
        let libraryTracks = tracks
        let destination = manifestURL
        persistenceQueue.async {
            guard let data = try? JSONEncoder().encode(libraryTracks) else { return }
            try? data.write(to: destination, options: .atomic)
        }
    }

    private func savePlaylists() {
        let libraryPlaylists = playlists
        let destination = playlistsURL
        persistenceQueue.async {
            guard let data = try? JSONEncoder().encode(libraryPlaylists) else { return }
            try? data.write(to: destination, options: .atomic)
        }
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

struct ArtistProfile: Codable, Hashable, Sendable {
    var playCount: Int = 0
    var listenedSeconds: TimeInterval = 0
    var artworkFileName: String? = nil
}


// Minimal ZIP implementation using the "store" method (no compression).
// It keeps the backup interoperable with standard ZIP tools without external packages.
private enum ZIPStoreArchive {
    static func create(_ entries: [(String, Data)]) -> Data? {
        var output = Data()
        var central = Data()
        for (path, payload) in entries {
            guard let name = path.data(using: .utf8), name.count <= 65535,
                  payload.count <= Int(UInt32.max) else { return nil }
            let checksum = crc32(payload)
            let offset = output.count
            output.appendLE(UInt32(0x04034b50)); output.appendLE(UInt16(20))
            output.appendLE(UInt16(0x0800)); output.appendLE(UInt16(0))
            output.appendLE(UInt16(0)); output.appendLE(UInt16(0))
            output.appendLE(checksum); output.appendLE(UInt32(payload.count))
            output.appendLE(UInt32(payload.count)); output.appendLE(UInt16(name.count))
            output.appendLE(UInt16(0)); output.append(name); output.append(payload)

            central.appendLE(UInt32(0x02014b50)); central.appendLE(UInt16(20))
            central.appendLE(UInt16(20)); central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0)); central.appendLE(UInt16(0))
            central.appendLE(UInt16(0)); central.appendLE(checksum)
            central.appendLE(UInt32(payload.count)); central.appendLE(UInt32(payload.count))
            central.appendLE(UInt16(name.count)); central.appendLE(UInt16(0))
            central.appendLE(UInt16(0)); central.appendLE(UInt16(0))
            central.appendLE(UInt16(0)); central.appendLE(UInt32(0))
            central.appendLE(UInt32(offset)); central.append(name)
        }
        guard entries.count <= 65535, central.count <= Int(UInt32.max),
              output.count <= Int(UInt32.max) else { return nil }
        let centralOffset = output.count
        output.append(central)
        output.appendLE(UInt32(0x06054b50)); output.appendLE(UInt16(0))
        output.appendLE(UInt16(0)); output.appendLE(UInt16(entries.count))
        output.appendLE(UInt16(entries.count)); output.appendLE(UInt32(central.count))
        output.appendLE(UInt32(centralOffset)); output.appendLE(UInt16(0))
        return output
    }

    static func read(_ data: Data) -> [String: Data]? {
        let lowerBound = max(0, data.count - 65_557)
        guard data.count >= 22 else { return nil }
        var endOffset: Int?
        for offset in stride(from: data.count - 22, through: lowerBound, by: -1) {
            if data.readLE(UInt32.self, at: offset) == 0x06054b50 {
                endOffset = offset; break
            }
        }
        guard let end = endOffset,
              let count = data.readLE(UInt16.self, at: end + 10),
              let centralOffset = data.readLE(UInt32.self, at: end + 16) else { return nil }
        var cursor = Int(centralOffset)
        var result: [String: Data] = [:]
        for _ in 0..<count {
            guard data.readLE(UInt32.self, at: cursor) == 0x02014b50,
                  let method = data.readLE(UInt16.self, at: cursor + 10),
                  let checksum = data.readLE(UInt32.self, at: cursor + 16),
                  let compressedSize = data.readLE(UInt32.self, at: cursor + 20),
                  let nameLength = data.readLE(UInt16.self, at: cursor + 28),
                  let extraLength = data.readLE(UInt16.self, at: cursor + 30),
                  let commentLength = data.readLE(UInt16.self, at: cursor + 32),
                  let localOffset = data.readLE(UInt32.self, at: cursor + 42) else { return nil }
            let nameStart = cursor + 46
            let nameEnd = nameStart + Int(nameLength)
            guard nameEnd <= data.count,
                  let name = String(data: data.subdata(in: nameStart..<nameEnd), encoding: .utf8),
                  method == 0,
                  data.readLE(UInt32.self, at: Int(localOffset)) == 0x04034b50,
                  let localNameLength = data.readLE(UInt16.self, at: Int(localOffset) + 26),
                  let localExtraLength = data.readLE(UInt16.self, at: Int(localOffset) + 28) else { return nil }
            let payloadStart = Int(localOffset) + 30 + Int(localNameLength) + Int(localExtraLength)
            let payloadEnd = payloadStart + Int(compressedSize)
            guard payloadEnd <= data.count else { return nil }
            let payload = data.subdata(in: payloadStart..<payloadEnd)
            guard crc32(payload) == checksum else { return nil }
            result[name] = payload
            cursor = nameEnd + Int(extraLength) + Int(commentLength)
        }
        return result
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
    func readLE<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T? {
        guard offset >= 0, offset + MemoryLayout<T>.size <= count else { return nil }
        var value: T = 0
        for index in 0..<MemoryLayout<T>.size {
            value |= T(self[offset + index]) << (index * 8)
        }
        return value
    }
}
