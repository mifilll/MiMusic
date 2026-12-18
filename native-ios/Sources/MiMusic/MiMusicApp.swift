import SwiftUI
import UniformTypeIdentifiers

@main
struct MiMusicApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerEngine()
    @State private var showingImporter = false

    var body: some Scene {
        WindowGroup {
            TabView {
                LibraryView(library: library, player: player, showingImporter: $showingImporter)
                    .tabItem { Label("Медиатека", systemImage: "music.note.list") }
                FavoritesView(library: library, player: player)
                    .tabItem { Label("Избранное", systemImage: "heart") }
                RecentView(library: library, player: player)
                    .tabItem { Label("Недавно", systemImage: "clock") }
                PlaylistsView(library: library, player: player)
                    .tabItem { Label("Плейлисты", systemImage: "square.stack") }
                NowPlayingView(player: player)
                    .tabItem { Label("Сейчас", systemImage: "waveform") }
                SettingsView(library: library)
                    .tabItem { Label("Настройки", systemImage: "slider.horizontal.3") }
            }
            .tint(.white)
            .preferredColorScheme(.dark)
            .onAppear { player.onTrackStarted = { library.recordPlayback($0) } }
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

private struct LibraryView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    @Binding var showingImporter: Bool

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
                        Section("Все треки") {
                            ForEach(library.filteredTracks) { track in
                                TrackRow(track: track,
                                         isCurrent: player.currentTrack?.id == track.id,
                                         play: { play(library.filteredTracks, at: library.filteredTracks.firstIndex(of: track) ?? 0) },
                                         favorite: { library.toggleFavorite(track) })
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) { library.delete(track) } label: {
                                        Label("Удалить", systemImage: "trash")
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

private struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    var play: () -> Void
    var favorite: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.09))
                    Image(systemName: isCurrent ? "waveform" : "music.note")
                        .foregroundStyle(isCurrent ? Color.white : Color.secondary)
                }.frame(width: 44, height: 44)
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
                        TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id,
                                 play: { player.play(library.favoriteTracks, startingAt: library.favoriteTracks.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                                 favorite: { library.toggleFavorite(track) })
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
                                 play: { player.play(library.recentTracks, startingAt: library.recentTracks.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                                 favorite: { library.toggleFavorite(track) })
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
                         favorite: { library.toggleFavorite(track) })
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
        }.navigationTitle(playlist.name).navigationBarTitleDisplayMode(.inline)
    }
}

private struct NowPlayingView: View {
    @ObservedObject var player: PlayerEngine
    var body: some View {
        NavigationStack {
            VStack(spacing: 25) {
                Spacer()
                ZStack {
                    RoundedRectangle(cornerRadius: 30).fill(
                        LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.035)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    Image(systemName: "waveform").font(.system(size: 88, weight: .light))
                        .foregroundStyle(.white.opacity(0.9))
                }.aspectRatio(1, contentMode: .fit).padding(.horizontal, 28)
                VStack(spacing: 7) {
                    Text(player.currentTrack?.title ?? "Ничего не играет")
                        .font(.title2.bold()).lineLimit(1)
                    Text(player.currentTrack?.artist ?? "Выбери трек в медиатеке")
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                VStack(spacing: 6) {
                    Slider(value: Binding(get: { player.currentTime }, set: { player.seek(to: $0) }),
                           in: 0...max(player.duration, 1))
                    HStack {
                        Text(timeString(player.currentTime))
                        Spacer()
                        Text("-" + timeString(max(0, player.duration - player.currentTime)))
                    }.font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }.padding(.horizontal, 28)
                HStack(spacing: 46) {
                    Button { player.previous() } label: { Image(systemName: "backward.end.fill").font(.title2) }
                    Button { player.togglePlayback() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 27, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 72, height: 72).background(.white, in: Circle())
                    }
                    Button { player.next() } label: { Image(systemName: "forward.end.fill").font(.title2) }
                }.buttonStyle(.plain)
                Picker("Скорость", selection: $player.playbackRate) {
                    Text("0.75×").tag(Float(0.75)); Text("1×").tag(Float(1))
                    Text("1.25×").tag(Float(1.25)); Text("1.5×").tag(Float(1.5)); Text("2×").tag(Float(2))
                }.pickerStyle(.segmented).padding(.horizontal, 28)
                Spacer()
            }.padding(.vertical, 24).navigationTitle("Сейчас играет").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var library: LibraryStore
    @State private var exportURL: URL?
    @State private var showingImport = false
    @State private var showingExport = false

    var body: some View {
        NavigationStack {
            List {
                Section("Медиатека") {
                    LabeledContent("Треков", value: "\(library.tracks.count)")
                    LabeledContent("Плейлистов", value: "\(library.playlists.count)")
                }
                Section("Резервная копия") {
                    Button { exportURL = library.exportLibrary(); showingExport = exportURL != nil } label: {
                        Label("Экспортировать библиотеку", systemImage: "square.and.arrow.up")
                    }
                    Button { showingImport = true } label: {
                        Label("Импортировать манифест", systemImage: "square.and.arrow.down")
                    }
                    Text("JSON сохраняет названия, исполнителей, избранное и плейлисты. Сами аудиофайлы необходимо перенести отдельно.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("О MiMusic") {
                    LabeledContent("Версия", value: "2.0")
                    Text("Локальный музыкальный плеер. Без аккаунта и без DJ-переходов.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Настройки")
            .fileExporter(isPresented: $showingExport, document: JSONFileDocument(url: exportURL),
                          contentType: .json, defaultFilename: "MiMusic-Library") { _ in }
            .fileImporter(isPresented: $showingImport, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    library.importLibrary(from: url)
                case .failure(let error):
                    print("Library restore picker failed: \(error)")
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

private struct JSONFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(url: URL?) { data = (try? Data(contentsOf: url ?? URL(fileURLWithPath: "/dev/null"))) ?? Data() }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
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
