import PhotosUI
import ImageIO
import UIKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct MiMusicApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerEngine()
    @State private var showingImporter = false
    @State private var showingNowPlaying = false
    @State private var isMiniPlayerHidden = false

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
            TabView {
                LibraryView(library: library, player: player, showingImporter: $showingImporter)
                    .tabItem { Label("Медиатека", systemImage: "music.note.list") }
                    .tag(0)
                FavoritesView(library: library, player: player)
                    .tabItem { Label("Избранное", systemImage: "heart") }
                    .tag(1)
                RecentView(library: library, player: player)
                    .tabItem { Label("Недавно", systemImage: "clock") }
                    .tag(2)
                PlaylistsView(library: library, player: player)
                    .tabItem { Label("Плейлисты", systemImage: "square.stack") }
                    .tag(3)
                SettingsView(library: library)
                    .tabItem { Label("Настройки", systemImage: "slider.horizontal.3") }
                    .tag(4)
            }
            .tint(.white)
            .preferredColorScheme(.dark)
            .allowsHitTesting(!library.isLoading)
            .overlay {
                if library.isLoading {
                    ProgressView("Загрузка медиатеки…")
                        .padding(.horizontal, 22)
                        .padding(.vertical, 16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .overlay(alignment: .topTrailing) {
                TelegramBanner()
                    .padding(.top, 8)
                    .padding(.trailing, 16)
            }
            .overlay(alignment: .bottom) {
                if let track = player.currentTrack, !isMiniPlayerHidden {
                    MiniPlayer(
                        track: track,
                        isPlaying: player.isPlaying,
                        artworkURL: library.artworkURL(for: track),
                        progress: player.progress,
                        togglePlayback: { player.togglePlayback() },
                        next: { player.next() },
                        open: { showingNowPlaying = true },
                        close: { isMiniPlayerHidden = true }
                    )
                    .padding(.horizontal, 12)
                    .padding(.bottom, 58)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: player.currentTrack?.id)
            .animation(.easeOut(duration: 0.16), value: isMiniPlayerHidden)
            .onChange(of: player.currentTrack?.id) { _ in
                isMiniPlayerHidden = false
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active {
                    library.flushListeningStats()
                }
            }
            .sheet(isPresented: $showingNowPlaying) {
                NowPlayingView(player: player, progress: player.progress, library: library)
                    .presentationDragIndicator(.visible)
            }
            .onAppear {
                player.onTrackStarted = { track in
                    library.recordPlayback(track)
                    isMiniPlayerHidden = false
                }
                player.onListeningTime = { track, seconds in library.recordListening(track, seconds: seconds) }
                player.onArtworkRequested = { track in
                    guard let url = library.artworkURL(for: track) else { return nil }
                    return UIImage(contentsOfFile: url.path)
                }
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [.audio, .mp3, .mpeg4Audio],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    library.importFiles(urls)
                case .failure(let error):
                    print("Audio picker failed: \(error)")
                }
            }
            .alert("Импорт музыки", isPresented: Binding(
                get: { library.lastImportSummary != nil },
                set: { if !$0 { library.clearImportSummary() } }
            )) {
                Button("Понятно") { library.clearImportSummary() }
            } message: {
                Text(library.lastImportSummary ?? "")
            }
        }
    }
}
}

private struct LibraryView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    @Binding var showingImporter: Bool
    @State private var editingTrack: Track?

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty {
                    EmptyLibraryView { showingImporter = true }
                } else {
                    List {
                        Section {
                            HStack(spacing: 12) {
                                Image(systemName: "music.note")
                                    .font(.title2).frame(width: 48, height: 48)
                                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(library.tracks.count) треков").font(.headline)
                                    Text("Локальная музыкальная коллекция").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button { play(library.tracks, at: 0) } label: {
                                    Image(systemName: "play.fill").font(.title3)
                                        .frame(width: 42, height: 42)
                                        .background(.white, in: Circle()).foregroundStyle(.black)
                                }.disabled(library.tracks.isEmpty)
                            }.padding(.vertical, 6).listRowBackground(Color.clear)
                        }
                        Section("Обзор медиатеки") {
                            NavigationLink {
                                ArtistBrowserView(library: library, player: player)
                            } label: {
                                Label {
                                    HStack {
                                        Text("Исполнители")
                                        Spacer()
                                        Text("\(library.artists.count)")
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "person.2")
                                        .frame(width: 30)
                                }
                            }
                            NavigationLink {
                                AlbumBrowserView(library: library, player: player)
                            } label: {
                                Label {
                                    HStack {
                                        Text("Альбомы")
                                        Spacer()
                                        Text("\(library.albums.count)")
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "square.stack")
                                        .frame(width: 30)
                                }
                            }
                        }
                        Section("Все треки") {
                            ForEach(library.filteredTracks) { track in
                                TrackRow(track: track,
                                         isCurrent: player.currentTrack?.id == track.id,
                                         artworkURL: library.artworkURL(for: track),
                                         play: { play(library.filteredTracks, at: library.filteredTracks.firstIndex(of: track) ?? 0) },
                                         favorite: { library.toggleFavorite(track) }).equatable()
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) { library.delete(track) } label: {
                                        Label("Удалить", systemImage: "trash")
                                    }
                                }
                                .contextMenu {
                                    Button {
                                        editingTrack = track
                                    } label: {
                                        Label("Изменить информацию", systemImage: "pencil")
                                    }
                                    if track.isFavorite {
                                        Button {
                                            library.toggleFavorite(track)
                                        } label: {
                                            Label("Убрать из избранного", systemImage: "heart.slash")
                                        }
                                    } else {
                                        Button {
                                            library.toggleFavorite(track)
                                        } label: {
                                            Label("В избранное", systemImage: "heart")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .searchable(text: $library.searchText, prompt: "Трек, исполнитель или альбом")
                }
            }
            .navigationTitle("MiMusic")
            .sheet(item: $editingTrack) { track in
                TrackMetadataEditor(track: track) { title, artist, album in
                    library.updateMetadata(for: track, title: title, artist: artist, album: album)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showingImporter = true } label: { Image(systemName: "plus") }
                }
            }
        }
    }

    private func play(_ tracks: [Track], at index: Int) {
        player.play(tracks, startingAt: index, fileURL: library.fileURL)
    }
}

private struct ArtistBrowserView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine

    var body: some View {
        List(library.artists, id: \.self) { artist in
            NavigationLink {
                ArtistDetailView(artist: artist, library: library, player: player)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle")
                        .font(.title2)
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.08), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(artist)
                        Text("\(library.tracks(byArtist: artist).count) треков")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Исполнители")
    }
}

private struct ArtistDetailView: View {
    let artist: String
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var selectedArtistPhoto: PhotosPickerItem?

    private var artistTracks: [Track] { library.tracks(byArtist: artist) }
    private var profile: ArtistProfile { library.artistProfile(for: artist) }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        ArtworkThumbnail(
                            url: library.artistArtworkURL(for: artist),
                            fallback: "person.fill",
                            prominentFallback: true
                        )
                        .frame(width: 112, height: 112)
                        .clipShape(Circle())
                        PhotosPicker(selection: $selectedArtistPhoto, matching: .images) {
                            Image(systemName: "pencil")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .frame(width: 30, height: 30)
                                .background(.white, in: Circle())
                        }
                        .offset(x: 2, y: 2)
                    }
                    Text(artist).font(.title2.bold())
                    Text("\(artistTracks.count) треков")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 22) {
                        VStack(spacing: 3) {
                            Text("\(profile.playCount)").font(.headline.monospacedDigit())
                            Text("Запусков").font(.caption2).foregroundStyle(.secondary)
                        }
                        VStack(spacing: 3) {
                            Text(listeningDuration(profile.listenedSeconds)).font(.headline.monospacedDigit())
                            Text("Прослушано").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        player.play(artistTracks, startingAt: 0, fileURL: library.fileURL)
                    } label: {
                        Label("Слушать", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 22).padding(.vertical, 11)
                            .background(.white, in: Capsule())
                            .foregroundStyle(.black)
                    }
                    .disabled(artistTracks.isEmpty)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section("Треки") {
                ForEach(Array(artistTracks.enumerated()), id: \.element.id) { index, track in
                    TrackRow(
                        track: track,
                        isCurrent: player.currentTrack?.id == track.id,
                        artworkURL: library.artworkURL(for: track),
                        play: { player.play(artistTracks, startingAt: index, fileURL: library.fileURL) },
                        favorite: { library.toggleFavorite(track) }
                    ).equatable()
                }
            }
        }
        .onChange(of: selectedArtistPhoto) { item in
            Task {
                guard let data = try? await item?.loadTransferable(type: Data.self) else { return }
                library.updateArtistArtwork(for: artist, imageData: data)
                selectedArtistPhoto = nil
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(artist)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func listeningDuration(_ seconds: TimeInterval) -> String {
    let minutes = Int(max(0, seconds) / 60)
    if minutes < 60 { return "\(minutes) мин" }
    return "\(minutes / 60) ч \(minutes % 60) мин"
}

private struct AlbumBrowserView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine

    var body: some View {
        List(library.albums, id: \.self) { album in
            NavigationLink {
                AlbumDetailView(album: album, library: library, player: player)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack")
                        .font(.title2)
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(album)
                        let items = library.tracks(inAlbum: album)
                        Text("\(items.first?.artist ?? "Исполнитель неизвестен") · \(items.count) треков")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .navigationTitle("Альбомы")
    }
}

private struct AlbumDetailView: View {
    let album: String
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine

    private var albumTracks: [Track] { library.tracks(inAlbum: album) }

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(album).font(.title2.bold())
                        Text("\(albumTracks.count) треков")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        player.play(albumTracks, startingAt: 0, fileURL: library.fileURL)
                    } label: {
                        Image(systemName: "play.fill")
                            .frame(width: 42, height: 42)
                            .background(.white, in: Circle())
                            .foregroundStyle(.black)
                    }
                    .disabled(albumTracks.isEmpty)
                }
                .padding(.vertical, 6)
            }
            Section("Треки") {
                ForEach(Array(albumTracks.enumerated()), id: \.element.id) { index, track in
                    TrackRow(
                        track: track,
                        isCurrent: player.currentTrack?.id == track.id,
                        artworkURL: library.artworkURL(for: track),
                        play: { player.play(albumTracks, startingAt: index, fileURL: library.fileURL) },
                        favorite: { library.toggleFavorite(track) }
                    ).equatable()
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(album)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TrackMetadataEditor: View {
    let track: Track
    var save: (String, String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var artist: String
    @State private var album: String

    init(track: Track, save: @escaping (String, String, String) -> Void) {
        self.track = track
        self.save = save
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _album = State(initialValue: track.album)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Информация о треке") {
                    TextField("Название", text: $title)
                    TextField("Исполнитель", text: $artist)
                    TextField("Альбом", text: $album)
                }
            }
            .navigationTitle("Изменить трек")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        save(title, artist, album)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct EmptyLibraryView: View {
    var importAction: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform").font(.system(size: 64, weight: .light)).foregroundStyle(.secondary)
            Text("Твоя музыка. Твои правила.").font(.title2.bold())
            Text("Добавь аудиофайлы с iPhone — они сохранятся локально в приложении.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button(action: importAction) {
                Label("Импортировать музыку", systemImage: "plus")
                    .font(.headline).padding(.horizontal, 22).padding(.vertical, 13)
                    .background(.white, in: Capsule()).foregroundStyle(.black)
            }
        }.padding(32)
    }
}

private struct TrackRow: View, Equatable {
    static func == (lhs: TrackRow, rhs: TrackRow) -> Bool {
        lhs.track == rhs.track &&
        lhs.isCurrent == rhs.isCurrent &&
        lhs.artworkURL == rhs.artworkURL
    }
    let track: Track
    let isCurrent: Bool
    var artworkURL: URL? = nil
    var play: () -> Void
    var favorite: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.09))
                    ArtworkThumbnail(url: artworkURL, fallback: isCurrent ? "waveform" : "music.note")
                }.frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
            Button(action: play) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                    Text(track.artist == "Unknown Artist" ? track.album : track.artist)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }.buttonStyle(.plain)
            Spacer(minLength: 4)
            if track.duration > 0 {
                Text(timeString(track.duration)).font(.caption2).foregroundStyle(.tertiary).monospacedDigit()
            }
            Button(action: favorite) {
                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(track.isFavorite ? Color.pink : Color.secondary)
            }.buttonStyle(.plain)
        }.padding(.vertical, 3)
    }
}

private struct FavoritesView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    var body: some View {
        NavigationStack {
            Group {
                if library.favoriteTracks.isEmpty {
                    PlaceholderView(title: "Пока пусто", subtitle: "Отмечай треки сердечком, чтобы собрать избранное.", icon: "heart")
                } else {
                    List(library.favoriteTracks) { track in
                        TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id, artworkURL: library.artworkURL(for: track),
                                 play: { player.play(library.favoriteTracks, startingAt: library.favoriteTracks.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                                 favorite: { library.toggleFavorite(track) }).equatable()
                    }.listStyle(.insetGrouped)
                }
            }.navigationTitle("Избранное")
        }
    }
}

private struct RecentView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine

    var body: some View {
        NavigationStack {
            Group {
                if library.recentTracks.isEmpty {
                    PlaceholderView(title: "Пока ничего нет", subtitle: "Треки появятся здесь после начала воспроизведения.", icon: "clock")
                } else {
                    List(library.recentTracks) { track in
                        TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id,
                                 artworkURL: library.artworkURL(for: track),
                                 play: { player.play(library.recentTracks, startingAt: library.recentTracks.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                                 favorite: { library.toggleFavorite(track) }).equatable()
                    }.listStyle(.insetGrouped)
                }
            }.navigationTitle("Недавно прослушано")
        }
    }
}

private struct PlaylistsView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var showingCreate = false
    @State private var playlistName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.playlists) { playlist in
                    NavigationLink {
                        PlaylistDetailView(playlist: playlist, library: library, player: player)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(playlist.name)
                                Text("\(library.tracks(in: playlist).count) треков").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "music.note.list")
                                .frame(width: 42, height: 42)
                                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { library.delete(playlist) } label: { Label("Удалить", systemImage: "trash") }
                    }
                }
            }
            .overlay {
                if library.playlists.isEmpty {
                    PlaceholderView(title: "Нет плейлистов", subtitle: "Создай первый плейлист и добавь в него музыку.", icon: "square.stack")
                }
            }
            .navigationTitle("Плейлисты")
            .toolbar {
                Button { showingCreate = true } label: { Image(systemName: "plus") }
            }
            .alert("Новый плейлист", isPresented: $showingCreate) {
                TextField("Название", text: $playlistName)
                Button("Отмена", role: .cancel) { playlistName = "" }
                Button("Создать") { library.createPlaylist(name: playlistName); playlistName = "" }
            }
        }
    }
}

private struct PlaylistDetailView: View {
    let playlist: MusicPlaylist
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var showingEditor = false

    var body: some View {
        let items = library.tracks(in: playlist)
        List {
            if !items.isEmpty {
                Button { player.play(items, startingAt: 0, fileURL: library.fileURL) } label: {
                    Label("Слушать всё", systemImage: "play.fill")
                }
            }
            ForEach(items) { track in
                TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id,
                         play: { player.play(items, startingAt: items.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                         favorite: { library.toggleFavorite(track) }).equatable()
                .swipeActions {
                    Button(role: .destructive) { library.remove(track, from: playlist) } label: {
                        Label("Убрать", systemImage: "minus")
                    }
                }
            }
            if !library.tracks.isEmpty {
                Section("Добавить треки") {
                    ForEach(library.tracks.filter { !playlist.trackIDs.contains($0.id) }) { track in
                        Button { library.add(track, to: playlist) } label: {
                            Label("\(track.title) — \(track.artist)", systemImage: "plus.circle")
                        }.foregroundStyle(.primary)
                    }
                }
            }
        }
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { showingEditor = true } label: {
                Image(systemName: "pencil")
            }
            .accessibilityLabel("Изменить плейлист")
        }
        .sheet(isPresented: $showingEditor) {
            PlaylistMetadataEditor(
                playlist: library.playlists.first(where: { $0.id == playlist.id }) ?? playlist,
                library: library
            )
        }
    }
}

private struct PlaylistMetadataEditor: View {
    let playlist: MusicPlaylist
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var author: String
    @State private var selectedCover: PhotosPickerItem?
    @State private var selectedImage: UIImage?
    @State private var clearArtwork = false

    init(playlist: MusicPlaylist, library: LibraryStore) {
        self.playlist = playlist
        self.library = library
        _name = State(initialValue: playlist.name)
        _author = State(initialValue: playlist.author ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Обложка") {
                    HStack(spacing: 16) {
                        Group {
                            if let selectedImage {
                                Image(uiImage: selectedImage).resizable().scaledToFill()
                            } else {
                                ArtworkThumbnail(
                                    url: library.playlistArtworkURL(for: playlist),
                                    fallback: "music.note.list",
                                    prominentFallback: true
                                )
                            }
                        }
                        .frame(width: 92, height: 92)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $selectedCover, matching: .images) {
                                Label("Выбрать фото", systemImage: "photo")
                            }
                            if library.playlistArtworkURL(for: playlist) != nil || selectedImage != nil {
                                Button("Убрать обложку", role: .destructive) {
                                    selectedImage = nil
                                    selectedCover = nil
                                    clearArtwork = true
                                }
                            }
                        }
                    }
                    .onChange(of: selectedCover) { item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self),
                               let image = UIImage(data: data) {
                                selectedImage = image
                                clearArtwork = false
                            }
                        }
                    }
                }
                Section("Информация") {
                    TextField("Название плейлиста", text: $name)
                    TextField("Автор", text: $author)
                }
            }
            .navigationTitle("Плейлист")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        library.updatePlaylist(
                            playlist,
                            name: name,
                            author: author,
                            artworkData: selectedImage?.jpegData(compressionQuality: 0.9),
                            clearArtwork: clearArtwork
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct MiniPlayer: View {
    let track: Track
    let isPlaying: Bool
    let artworkURL: URL?
    @ObservedObject var progress: PlayerProgress
    var togglePlayback: () -> Void
    var next: () -> Void
    var open: () -> Void
    var close: () -> Void

    private var progressFraction: CGFloat {
        guard progress.duration.isFinite, progress.duration > 0 else { return 0 }
        return CGFloat(min(max(progress.currentTime / progress.duration, 0), 1))
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 11) {
                Button(action: open) {
                    HStack(spacing: 11) {
                        MiniArtwork(url: artworkURL)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            Text(track.artist)
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Открыть плеер")

                Button(action: togglePlayback) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Пауза" : "Продолжить")

                Button(action: next) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 30, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Следующий трек")

            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(.white.opacity(0.86))
                        .frame(width: geometry.size.width * progressFraction)
                }
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onEnded { value in
                    if value.translation.height > 28 {
                        close()
                    }
                }
        )
        .accessibilityHint("Смахни вниз, чтобы скрыть мини-плеер")
    }
}


private enum ArtworkImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 300
        return cache
    }()

    static func image(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = values?.fileSize ?? 0
        let key = "\(url.path)|\(modified)|\(size)|\(Int(maxPixelSize))" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        cache.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }
}

private struct ArtworkThumbnail: View {
    let url: URL?
    let fallback: String
    var prominentFallback = false
    var maxPixelSize: CGFloat = 512
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if prominentFallback {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.34, green: 0.38, blue: 0.50),
                                         Color(red: 0.12, green: 0.14, blue: 0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: fallback)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                }
            } else {
                Image(systemName: fallback)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            let pixelSize = maxPixelSize
            let loadedImage = await Task.detached(priority: .utility) {
                ArtworkImageCache.image(at: url, maxPixelSize: pixelSize)
            }.value
            guard !Task.isCancelled else { return }
            image = loadedImage
        }
    }
}

private struct MiniArtwork: View {
    let url: URL?
    var body: some View {
        ArtworkThumbnail(url: url, fallback: "waveform", prominentFallback: true)
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct NowPlayingView: View {
    @ObservedObject var player: PlayerEngine
    @ObservedObject var progress: PlayerProgress
    @ObservedObject var library: LibraryStore
    @State private var showingQueue = false
    @State private var selectedArtwork: PhotosPickerItem?
    @State private var isScrubbing = false
    @State private var scrubTime: TimeInterval = 0

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.13, green: 0.15, blue: 0.21),
                        Color(red: 0.055, green: 0.06, blue: 0.085),
                        .black
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 25) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("MIMUSIC PLAYER")
                                    .font(.caption2.weight(.bold))
                                    .tracking(2.2)
                                    .foregroundStyle(.white.opacity(0.48))
                                Text("Сейчас играет")
                                    .font(.title2.bold())
                                    .foregroundStyle(.white)
                            }
                            Spacer()
                            Image(systemName: "airplayaudio")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.65))
                                .padding(12)
                                .background(.white.opacity(0.07), in: Circle())
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 18)

                        AlbumArtwork(
                            track: player.currentTrack,
                            artworkURL: player.currentTrack.flatMap { library.artworkURL(for: $0) }
                        )
                        .frame(maxWidth: 350)
                        .aspectRatio(1, contentMode: .fit)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: .infinity)

                        if let track = player.currentTrack {
                            HStack(spacing: 18) {
                                PhotosPicker(selection: $selectedArtwork, matching: .images) {
                                    Label("Изменить обложку", systemImage: "photo")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.82))
                                }
                                Button(role: .destructive) {
                                    library.updateArtwork(for: track, imageData: nil)
                                } label: {
                                    Label("Сбросить", systemImage: "arrow.uturn.backward")
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.58))
                                }
                                .disabled(library.artworkURL(for: track) == nil)
                            }
                            .buttonStyle(.plain)
                            .onChange(of: selectedArtwork) { item in
                                guard let item else { return }
                                Task {
                                    if let data = try? await item.loadTransferable(type: Data.self),
                                       let image = UIImage(data: data),
                                       let jpegData = image.jpegData(compressionQuality: 0.92) {
                                        library.updateArtwork(for: track, imageData: jpegData)
                                    }
                                    selectedArtwork = nil
                                }
                            }
                        }

                        VStack(spacing: 7) {
                            Text(player.currentTrack?.title ?? "Выбери трек")
                                .font(.title2.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .foregroundStyle(.white)
                            Text(player.currentTrack?.artist ?? "Твоя музыка будет здесь")
                                .font(.subheadline)
                                .lineLimit(1)
                                .foregroundStyle(.white.opacity(0.62))
                            if let album = player.currentTrack?.album,
                               !album.isEmpty, album != "Unknown Album" {
                                Text(album.uppercased())
                                    .font(.caption2.weight(.medium))
                                    .tracking(1.3)
                                    .lineLimit(1)
                                    .foregroundStyle(.white.opacity(0.38))
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 28)

                        VStack(spacing: 7) {
                            Slider(
                                value: Binding(
                                    get: { isScrubbing ? scrubTime : progress.currentTime },
                                    set: { scrubTime = $0 }
                                ),
                                in: 0...max(progress.duration, 1),
                                onEditingChanged: { editing in
                                    if editing {
                                        scrubTime = progress.currentTime
                                        isScrubbing = true
                                        player.beginInteractiveSeek()
                                    } else {
                                        player.endInteractiveSeek(at: scrubTime)
                                        isScrubbing = false
                                    }
                                }
                            )
                            .tint(.white)
                            .disabled(player.currentTrack == nil)

                            HStack {
                                Text(timeString(isScrubbing ? scrubTime : progress.currentTime))
                                Spacer()
                                Text("-" + timeString(max(0, progress.duration - (isScrubbing ? scrubTime : progress.currentTime))))
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.48))
                        }
                        .padding(.horizontal, 28)

                        HStack(spacing: 48) {
                            Button { player.previous() } label: {
                                Image(systemName: "backward.end.fill")
                                    .font(.system(size: 23, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 42, height: 54)
                            }
                            .disabled(player.currentTrack == nil)

                            Button { player.togglePlayback() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 27, weight: .bold))
                                    .foregroundStyle(.black)
                                    .offset(x: player.isPlaying ? 0 : 2)
                                    .frame(width: 74, height: 74)
                                    .background(.white, in: Circle())
                                    .shadow(color: .white.opacity(0.16), radius: 18)
                            }
                            .disabled(player.currentTrack == nil)

                            Button { player.next() } label: {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 23, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 42, height: 54)
                            }
                            .disabled(player.currentTrack == nil)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)

                        HStack(spacing: 24) {
                            Button { player.toggleShuffle() } label: {
                                Label("Перемешать", systemImage: "shuffle")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(player.isShuffled ? .white : .white.opacity(0.48))
                            }
                            Button { player.cycleRepeatMode() } label: {
                                Label(player.repeatMode.title,
                                      systemImage: player.repeatMode == .one ? "repeat.1" : "repeat")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.48) : .white)
                            }
                            Button { showingQueue = true } label: {
                                Label("Очередь · \(player.queueTracks.count)", systemImage: "list.bullet")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                            .disabled(player.queueTracks.isEmpty)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)


                    }
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $showingQueue) {
            PlaybackQueueView(player: player)
        }
        .presentationDragIndicator(.visible)
    }
}

private struct PlaybackQueueView: View {
    @ObservedObject var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let current = player.currentTrack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("СЕЙЧАС ИГРАЕТ")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(current.title).font(.headline)
                            Text(current.artist).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("Далее · \(player.queueTracks.count)") {
                    ForEach(Array(player.queueTracks.enumerated()), id: \.element.id) { index, track in
                        HStack(spacing: 12) {
                            Button {
                                player.playQueuedTrack(at: index)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: track.id == player.queueCurrentTrackID ? "waveform" : "music.note")
                                        .foregroundStyle(track.id == player.queueCurrentTrackID ? .primary : .secondary)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.title)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(track.artist)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if track.id == player.queueCurrentTrackID {
                                        Text("Играет")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Spacer(minLength: 0)
                            Button(role: .destructive) {
                                player.removeQueuedTrack(at: index)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Убрать из очереди")
                        }
                        .padding(.vertical, 2)
                    }
                    .onMove { source, destination in
                        guard let index = source.first else { return }
                        player.moveQueuedTrack(from: index, to: destination)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .listStyle(.insetGrouped)
            .navigationTitle("Очередь воспроизведения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

private struct AlbumArtwork: View {
    let track: Track?
    var artworkURL: URL? = nil
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.34, green: 0.38, blue: 0.52),
                            Color(red: 0.16, green: 0.19, blue: 0.29),
                            Color(red: 0.09, green: 0.10, blue: 0.17)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Circle()
                .stroke(.white.opacity(0.12), lineWidth: 1)
                .padding(24)
            Circle()
                .stroke(.white.opacity(0.09), lineWidth: 1)
                .padding(52)
            Circle()
                .fill(.white.opacity(0.035))
                .padding(80)

            VStack(spacing: 15) {
                Image(systemName: track == nil ? "music.note" : "waveform")
                    .font(.system(size: 76, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.92))
                Text(track == nil ? "YOUR LIBRARY" : "NOW PLAYING")
                    .font(.caption2.weight(.bold))
                    .tracking(3)
                    .foregroundStyle(.white.opacity(0.52))
            }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.38), radius: 24, y: 14)
        .task(id: artworkURL) {
            guard let artworkURL else {
                image = nil
                return
            }
            image = await Task.detached(priority: .utility) {
                ArtworkImageCache.image(at: artworkURL, maxPixelSize: 1400)
            }.value
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var library: LibraryStore
    @State private var backupURL: URL?
    @State private var showingBackupImport = false
    @State private var showingBackupExport = false

    var body: some View {
        NavigationStack {
            List {
                Section("Медиатека") {
                    LabeledContent("Треков", value: "\(library.tracks.count)")
                    LabeledContent("Плейлистов", value: "\(library.playlists.count)")
                }
                Section("Полная резервная копия") {
                    Button {
                        Task {
                            let exportedURL = await library.exportBackup()
                            backupURL = exportedURL
                            showingBackupExport = exportedURL != nil
                        }
                    } label: {
                        Label("Создать ZIP-копию", systemImage: "archivebox")
                    }
                    Button { showingBackupImport = true } label: {
                        Label("Восстановить из ZIP", systemImage: "arrow.down.doc")
                    }
                    Text("ZIP включает музыку, обложки, плейлисты, избранное, историю и статистику артистов. Восстановление заменяет текущую медиатеку.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("О MiMusic") {
                    LabeledContent("Версия", value: "2.0")
                    Text("Локальный музыкальный плеер. Без аккаунта и без DJ-переходов.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Настройки")
            .fileExporter(isPresented: $showingBackupExport, document: ZIPFileDocument(url: backupURL),
                          contentType: .zip, defaultFilename: "MiMusic-Backup") { _ in }
            .fileImporter(isPresented: $showingBackupImport, allowedContentTypes: [.zip]) { result in
                switch result {
                case .success(let url): library.importBackup(from: url)
                case .failure(let error): print("ZIP restore picker failed: \(error)")
                }
            }
            .alert("Восстановление библиотеки", isPresented: Binding(
                get: { library.lastLibraryImportSummary != nil },
                set: { if !$0 { library.clearLibraryImportSummary() } }
            )) {
                Button("Понятно") { library.clearLibraryImportSummary() }
            } message: {
                Text(library.lastLibraryImportSummary ?? "")
            }
        }
    }
}


private struct ZIPFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    private var sourceURL: URL?
    private var data: Data

    init(url: URL?) {
        sourceURL = url
        data = Data()
    }

    init(configuration: ReadConfiguration) throws {
        sourceURL = nil
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let contents = try sourceURL.map { try Data(contentsOf: $0) } ?? data
        return FileWrapper(regularFileWithContents: contents)
    }
}

private func timeString(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite else { return "0:00" }
    let value = Int(max(0, seconds))
    return String(format: "%d:%02d", value / 60, value % 60)
}

private struct PlaceholderView: View {
    let title: String
    let subtitle: String
    let icon: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 42)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(32)
    }
}

private struct TelegramBanner: View {
    private let channelURL = URL(string: "https://t.me/MiFMusic")

    var body: some View {
        if let channelURL {
            Link(destination: channelURL) {
                HStack(spacing: 7) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("@MiFMusic")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Открыть Telegram-канал MiMusic")
        }
    }
}
