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
    @State private var presentedTrack: Track?
    @State private var isMiniPlayerHidden = false
    @State private var selectedTab = 0

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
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
            .overlay(alignment: .bottom) {
                if let track = player.currentTrack, !isMiniPlayerHidden {
                    MiniPlayer(
                        track: track,
                        isPlaying: player.isPlaying,
                        artworkURL: library.artworkURL(for: track),
                        progress: player.progress,
                        togglePlayback: { player.togglePlayback() },
                        next: { player.next() },
                        open: {
                            guard let track = player.currentTrack else { return }
                            presentedTrack = track
                            showingNowPlaying = true
                        },
                        close: { player.stopCurrentTrack(); isMiniPlayerHidden = true }
                    )
                    .padding(.horizontal, 12)
                    .padding(.bottom, 58)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.spring(response: 0.34, dampingFraction: 0.88), value: player.currentTrack?.id)
                }
            }
            .onChange(of: player.currentTrack?.id) { _ in
                if player.currentTrack != nil {
                    isMiniPlayerHidden = false
                }
                WidgetSync.update(player: player, library: library)
            }
            .onChange(of: library.tracks.map(\.id)) { _ in
                // The library is loaded asynchronously; publish a fresh snapshot once it arrives.
                WidgetSync.update(player: player, library: library)
            }
            .onChange(of: library.favoriteTracks.map(\.id)) { _ in
                WidgetSync.update(player: player, library: library)
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active {
                    library.flushListeningStats()
                } else {
                    // Refresh after returning from the background so WidgetKit gets current data.
                    WidgetSync.update(player: player, library: library)
                }
            }
            .onChange(of: player.isPlaying) { isPlaying in
                if !isPlaying {
                    library.flushListeningStats()
                }
                WidgetSync.update(player: player, library: library)
            }
            .sheet(isPresented: $showingNowPlaying, onDismiss: {
                presentedTrack = nil
            }) {
                if let track = presentedTrack ?? player.currentTrack {
                    NowPlayingView(player: player, progress: player.progress, library: library, presentedTrack: track)
                        .presentationDragIndicator(.visible)
                } else {
                    Color(red: 0.018, green: 0.02, blue: 0.03)
                        .ignoresSafeArea()
                }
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
                WidgetSync.update(player: player, library: library)
            }
            .onOpenURL { url in
                guard url.scheme == "mimusic" else { return }
                switch url.host {
                case "now-playing":
                    if let track = player.currentTrack {
                        presentedTrack = track
                        showingNowPlaying = true
                    }
                case "favorites":
                    selectedTab = 1
                case "recent":
                    selectedTab = 2
                case "playlists":
                    selectedTab = 3
                case "settings":
                    selectedTab = 4
                case "library":
                    selectedTab = 0
                default:
                    break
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
    @State private var waveAccent = Color(red: 0.40, green: 0.72, blue: 0.92)

    private var currentArtworkURL: URL? {
        player.currentTrack.flatMap { library.artworkURL(for: $0) }
    }

    private let background = Color(red: 0.025, green: 0.027, blue: 0.038)

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    header

                    ZStack {
                        libraryHero
                            .opacity(player.currentTrack == nil ? 1 : 0)
                            .allowsHitTesting(player.currentTrack == nil)

                        if let track = player.currentTrack {
                            nowPlayingHero(track)
                                .opacity(1)
                                .allowsHitTesting(true)
                                .transition(.opacity)
                        }
                    }
                    .frame(height: 208)
                    .clipped()
                    .animation(.spring(response: 0.42, dampingFraction: 0.88), value: player.currentTrack != nil)

                    if !library.artists.isEmpty {
                        artistsShortcut
                    }

                    allTracksSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 132)
            }
            .background(background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .searchable(text: $library.searchText, prompt: "Трек, исполнитель или альбом")
            .sheet(item: $editingTrack) { track in
                TrackMetadataEditor(track: track) { title, artist, album in
                    library.updateMetadata(for: track, title: title, artist: artist, album: album)
                }
            }
            .task(id: currentArtworkURL) {
                let artworkURL = currentArtworkURL
                let image = await Task.detached(priority: .utility) {
                    artworkURL.flatMap { ArtworkImageCache.image(at: $0, maxPixelSize: 96) }
                }.value
                guard !Task.isCancelled else { return }
                waveAccent = ArtworkPalette.averageColor(from: image)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 17) {
            TelegramBanner()
                .frame(maxWidth: .infinity)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("MiMusic")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .tracking(-1.1)
                        .foregroundStyle(.white)
                    Text("Твоя музыка. Твоя коллекция.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.48))
                }
                Spacer()
                HStack(spacing: 10) {
                    Button {
                        showingImporter = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Добавить музыку")

                    Menu {
                        Button {
                            showingImporter = true
                        } label: {
                            Label("Добавить музыку", systemImage: "plus")
                        }
                        NavigationLink {
                            ArtistBrowserView(library: library, player: player)
                        } label: {
                            Label("Артисты и статистика", systemImage: "music.mic")
                        }
                        NavigationLink {
                            AlbumBrowserView(library: library, player: player)
                        } label: {
                            Label("Альбомы", systemImage: "square.stack")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                            .frame(width: 46, height: 46)
                            .background(.white.opacity(0.06), in: Circle())
                    }
                }
            }
        }
        .padding(.top, 5)
    }

    private func nowPlayingHero(_ track: Track) -> some View {
        Button {
            // The mini-player and full player remain the primary playback controls.
            player.togglePlayback()
        } label: {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [waveAccent.opacity(0.30), Color.white.opacity(0.055), Color.white.opacity(0.025)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                HStack(spacing: 16) {
                    ArtworkThumbnail(url: currentArtworkURL, fallback: "waveform", prominentFallback: true, maxPixelSize: 320)
                        .frame(width: 112, height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 15, y: 8)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(waveAccent)
                                .frame(width: 6, height: 6)
                            Text("СЕЙЧАС ИГРАЕТ")
                                .font(.caption2.weight(.bold))
                                .tracking(1.4)
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        Text(track.title)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .tracking(-0.45)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(1)
                        HStack(spacing: 7) {
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text(player.isPlaying ? "Продолжает звучать" : "На паузе")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.white.opacity(0.72))
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.09), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(height: 208)
    }

    private var libraryHero: some View {
        Button {
            if !library.tracks.isEmpty {
                play(library.tracks, at: 0)
            } else {
                showingImporter = true
            }
        } label: {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.20, green: 0.30, blue: 0.43),
                                Color(red: 0.10, green: 0.13, blue: 0.20),
                                Color(red: 0.07, green: 0.08, blue: 0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Circle()
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 210, height: 210)
                    .blur(radius: 1)
                    .offset(x: 210, y: -55)
                HStack(spacing: 15) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(library.tracks.isEmpty ? "ТВОЯ МУЗЫКА" : "ТВОЯ КОЛЛЕКЦИЯ")
                            .font(.caption2.weight(.bold))
                            .tracking(1.5)
                            .foregroundStyle(.white.opacity(0.58))
                        Text(library.tracks.isEmpty ? "Начни с любимого." : "Всё, что ты сохранил.")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .tracking(-0.55)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(library.tracks.isEmpty ? "Добавь музыку с iPhone — она останется с тобой." : "\(library.tracks.count) треков · своя музыка без ограничений")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.62))
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            Image(systemName: library.tracks.isEmpty ? "plus" : "play.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(library.tracks.isEmpty ? "Добавить музыку" : "Слушать всё")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .background(.white, in: Capsule())
                        .padding(.top, 3)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: library.tracks.isEmpty ? "music.note" : "square.stack.fill")
                        .font(.system(size: 66, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.22))
                        .rotationEffect(.degrees(-9))
                }
                .padding(22)
            }
            .frame(height: 208)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var artistsShortcut: some View {
        NavigationLink {
            ArtistBrowserView(library: library, player: player)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "music.mic")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(red: 0.34, green: 0.76, blue: 0.64))
                    .frame(width: 44, height: 44)
                    .background(Color(red: 0.34, green: 0.76, blue: 0.64).opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Исполнители")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("\(library.artists.count) исполнителей в медиатеке")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(13)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private func artworkSection(title: String, subtitle: String, tracks: [Track], sectionID: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                sectionHeading(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.42))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 13) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        Button {
                            play(tracks, at: index)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ArtworkThumbnail(url: library.artworkURL(for: track), fallback: "waveform", prominentFallback: true, maxPixelSize: 280)
                                    .frame(width: 132, height: 132)
                                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.94))
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.48))
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeading("Твои плейлисты")
                Spacer()
                NavigationLink {
                    PlaylistsView(library: library, player: player)
                } label: {
                    Text("Все")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.58))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 13) {
                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlist: playlist, library: library, player: player)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ArtworkThumbnail(url: library.playlistArtworkURL(for: playlist), fallback: "music.note.list", prominentFallback: true)
                                    .frame(width: 148, height: 148)
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                Text(playlist.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(width: 148, alignment: .leading)
                                Text("(library.tracks(in: playlist).count) треков")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.46))
                                    .frame(width: 148, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var allTracksSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    sectionHeading("Все треки")
                    Text("Твоя музыкальная библиотека")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.42))
                }
                Spacer()
                Text("\(library.filteredTracks.count)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.48))
            }

            if library.tracks.isEmpty {
                EmptyView()
            } else if library.filteredTracks.isEmpty {
                Text("Ничего не найдено")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.48))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(library.filteredTracks) { track in
                        TrackRow(
                            track: track,
                            isCurrent: player.currentTrack?.id == track.id,
                            artworkURL: library.artworkURL(for: track),
                            play: { play(library.filteredTracks, at: library.filteredTracks.firstIndex(of: track) ?? 0) },
                            favorite: { library.toggleFavorite(track) }
                        )
                        .equatable()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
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
                            Button {
                                library.toggleFavorite(track)
                            } label: {
                                Label(track.isFavorite ? "Убрать из избранного" : "В избранное",
                                      systemImage: track.isFavorite ? "heart.slash" : "heart")
                            }
                        }
                    }
                }
            }
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 21, weight: .bold, design: .rounded))
            .tracking(-0.45)
            .foregroundStyle(.white)
    }

    private func play(_ tracks: [Track], at index: Int) {
        player.play(tracks, startingAt: index, fileURL: library.fileURL)
    }
}

private struct MusicWaveView: View {
    let isPlaying: Bool
    let accent: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isPlaying)) { timeline in
            Canvas { context, size in
                let phase = isPlaying ? timeline.date.timeIntervalSinceReferenceDate : 0
                let center = size.height * 0.53
                let colors: [Color] = [
                    accent.opacity(0.52),
                    accent,
                    Color.white.opacity(0.58)
                ]

                for layer in 0..<4 {
                    var path = Path()
                    let layerPhase = phase * (0.62 + Double(layer) * 0.11) + Double(layer) * 0.82
                    let amplitude = size.height * (isPlaying ? 0.15 : 0.075) * (1.0 - Double(layer) * 0.105)
                    for step in 0...80 {
                        let progress = Double(step) / 80.0
                        let x = CGFloat(progress) * size.width
                        let envelope = pow(max(0, sin(progress * .pi)), 0.72)
                        let wave = sin(progress * 13.5 + layerPhase)
                            + 0.42 * sin(progress * 25.0 - layerPhase * 0.72)
                            + 0.18 * cos(progress * 39.0 + layerPhase * 0.4)
                        let y = center + CGFloat(wave * envelope) * amplitude
                        if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }

                    let color = colors[layer % colors.count]
                    context.stroke(
                        path,
                        with: .linearGradient(
                            Gradient(colors: [colors[0].opacity(0.12), color.opacity(0.92), colors[2].opacity(0.22)]),
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: size.width, y: size.height)
                        ),
                        style: StrokeStyle(
                            lineWidth: layer == 0 ? 2.8 : 1.35,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ArtistBrowserView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine

    private var rankedArtists: [String] {
        library.artists.sorted {
            let lhs = library.artistProfile(for: $0)
            let rhs = library.artistProfile(for: $1)
            if lhs.listenedSeconds != rhs.listenedSeconds {
                return lhs.listenedSeconds > rhs.listenedSeconds
            }
            if lhs.playCount != rhs.playCount {
                return lhs.playCount > rhs.playCount
            }
            return $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("ТВОЯ МУЗЫКАЛЬНАЯ ИСТОРИЯ")
                        .font(.caption2.weight(.bold))
                        .tracking(2)
                        .foregroundStyle(.white.opacity(0.42))
                    Text("Артисты")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .tracking(-0.9)
                        .foregroundStyle(.white)
                    Text("Кого ты слушаешь чаще всего")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.48))
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 7) {
                        Image(systemName: "headphones")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(listeningDuration(library.totalListeningSeconds))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("Всего прослушано")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.48))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 7) {
                        Image(systemName: "music.mic")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.65))
                        Text("\(library.artists.count)")
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                        Text("Исполнителей")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.48))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                if rankedArtists.isEmpty {
                    PlaceholderView(
                        title: "Артистов пока нет",
                        subtitle: "Добавь музыку с заполненными тегами исполнителя — здесь появятся профили и статистика.",
                        icon: "music.mic"
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    if !rankedArtists.prefix(3).isEmpty {
                        VStack(alignment: .leading, spacing: 13) {
                            Text("ТВОЙ ТОП")
                                .font(.caption2.weight(.bold))
                                .tracking(1.7)
                                .foregroundStyle(.white.opacity(0.42))
                            HStack(alignment: .bottom, spacing: 9) {
                                ForEach(Array(rankedArtists.prefix(3).enumerated()), id: \.element) { index, artist in
                                    NavigationLink {
                                        ArtistDetailView(artist: artist, library: library, player: player)
                                    } label: {
                                        VStack(spacing: 8) {
                                            ArtworkThumbnail(
                                                url: library.artistArtworkURL(for: artist),
                                                fallback: "person.fill",
                                                prominentFallback: true,
                                                maxPixelSize: 160
                                            )
                                            .frame(width: 68, height: 68)
                                            .clipShape(Circle())
                                            Text(artist)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity)
                                            Text(listeningDuration(library.artistProfile(for: artist).listenedSeconds))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.white.opacity(0.52))
                                                .lineLimit(1)
                                            Text("#\(index + 1)")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(index == 0 ? .yellow : .white.opacity(0.45))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .padding(.horizontal, 5)
                                        .background(.white.opacity(index == 0 ? 0.085 : 0.045),
                                                    in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("ВСЕ ИСПОЛНИТЕЛИ")
                            .font(.caption2.weight(.bold))
                            .tracking(1.7)
                            .foregroundStyle(.white.opacity(0.42))
                        LazyVStack(spacing: 7) {
                            ForEach(rankedArtists, id: \.self) { artist in
                                NavigationLink {
                                    ArtistDetailView(artist: artist, library: library, player: player)
                                } label: {
                                    HStack(spacing: 12) {
                                        ArtworkThumbnail(
                                            url: library.artistArtworkURL(for: artist),
                                            fallback: "person.fill",
                                            prominentFallback: true,
                                            maxPixelSize: 112
                                        )
                                        .frame(width: 48, height: 48)
                                        .clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(artist)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text("\(library.tracks(byArtist: artist).count) треков · \(library.artistProfile(for: artist).playCount) запусков")
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.46))
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Text(listeningDuration(library.artistProfile(for: artist).listenedSeconds))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.55))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.32))
                                    }
                                    .padding(11)
                                    .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 125)
        }
        .background(Color(red: 0.025, green: 0.027, blue: 0.038))
        .navigationTitle("Артисты")
        .navigationBarTitleDisplayMode(.inline)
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
                    ArtworkThumbnail(
                        url: library.artistArtworkURL(for: artist),
                        fallback: "person.fill",
                        prominentFallback: true
                    )
                    .frame(width: 112, height: 112)
                    .clipShape(Circle())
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
                    .buttonStyle(.borderedProminent)
                    .disabled(artistTracks.isEmpty)
                    PhotosPicker(selection: $selectedArtistPhoto, matching: .images) {
                        Label("Изменить фото артиста", systemImage: "photo")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 2)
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
        .scrollContentBackground(.hidden)
        .background(Color(red: 0.025, green: 0.027, blue: 0.038))
        .navigationTitle(artist)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func listeningDuration(_ seconds: TimeInterval) -> String {
    let safeSeconds = max(0, seconds)
    if safeSeconds < 60 { return "\(Int(safeSeconds)) сек" }
    let minutes = Int(safeSeconds / 60)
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
        .scrollContentBackground(.hidden)
        .background(Color(red: 0.025, green: 0.027, blue: 0.038))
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
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 3)
    }
}

private struct FavoritesView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ТВОЯ КОЛЛЕКЦИЯ").font(.caption2.weight(.bold)).tracking(2.2).foregroundStyle(.white.opacity(0.42))
                        Text("Избранное").font(.system(size: 32, weight: .bold, design: .rounded)).tracking(-0.9).foregroundStyle(.white)
                        Text("\(library.favoriteTracks.count) треков, которые хочется переслушивать").font(.subheadline).foregroundStyle(.white.opacity(0.48))
                    }.padding(.top, 12)
                    if library.favoriteTracks.isEmpty {
                        PlaceholderView(title: "Пока пусто", subtitle: "Отмечай треки сердечком, чтобы собрать избранное.", icon: "heart")
                            .frame(maxWidth: .infinity).padding(.vertical, 55)
                    } else {
                        LazyVStack(spacing: 5) {
                            ForEach(library.favoriteTracks) { track in
                                TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id,
                                         artworkURL: library.artworkURL(for: track),
                                         play: { player.play(library.favoriteTracks, startingAt: library.favoriteTracks.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                                         favorite: { library.toggleFavorite(track) })
                                    .equatable().padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            }
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 125)
            }
            .background(Color(red: 0.025, green: 0.027, blue: 0.038))
        }
    }
}

private struct RecentView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ТВОЯ АКТИВНОСТЬ").font(.caption2.weight(.bold)).tracking(2.2).foregroundStyle(.white.opacity(0.42))
                        Text("Недавно").font(.system(size: 32, weight: .bold, design: .rounded)).tracking(-0.9).foregroundStyle(.white)
                        Text("История прослушиваний").font(.subheadline).foregroundStyle(.white.opacity(0.48))
                    }.padding(.top, 12)
                    if library.recentTracks.isEmpty {
                        PlaceholderView(title: "Пока ничего нет", subtitle: "Треки появятся здесь после начала воспроизведения.", icon: "clock")
                            .frame(maxWidth: .infinity).padding(.vertical, 55)
                    } else {
                        LazyVStack(spacing: 5) {
                            ForEach(library.recentTracks) { track in
                                TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id,
                                         artworkURL: library.artworkURL(for: track),
                                         play: { player.play(library.recentTracks, startingAt: library.recentTracks.firstIndex(of: track) ?? 0, fileURL: library.fileURL) },
                                         favorite: { library.toggleFavorite(track) })
                                    .equatable().padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            }
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 125)
            }
            .background(Color(red: 0.025, green: 0.027, blue: 0.038))
        }
    }
}

private struct PlaylistsView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var showingCreate = false
    @State private var playlistName = ""
    private let columns = [GridItem(.flexible(), spacing: 13), GridItem(.flexible(), spacing: 13)]
    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("СОБРАНО ТОБОЙ").font(.caption2.weight(.bold)).tracking(2.2).foregroundStyle(.white.opacity(0.42))
                        Text("Плейлисты").font(.system(size: 32, weight: .bold, design: .rounded)).tracking(-0.9).foregroundStyle(.white)
                        Text("\(library.playlists.count) подборок для любого настроения").font(.subheadline).foregroundStyle(.white.opacity(0.48))
                    }.padding(.top, 12)
                    if library.playlists.isEmpty {
                        PlaceholderView(title: "Нет плейлистов", subtitle: "Создай первый плейлист и собери в нём любимую музыку.", icon: "square.stack")
                            .frame(maxWidth: .infinity).padding(.vertical, 55)
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(library.playlists) { playlist in
                                NavigationLink {
                                    PlaylistDetailView(playlist: playlist, library: library, player: player)
                                } label: {
                                    VStack(alignment: .leading, spacing: 9) {
                                        ZStack(alignment: .bottomTrailing) {
                                            ArtworkThumbnail(url: library.playlistArtworkURL(for: playlist), fallback: "music.note.list", prominentFallback: true)
                                                .aspectRatio(1, contentMode: .fill)
                                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                            Image(systemName: "play.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.black)
                                                .frame(width: 34, height: 34).background(.white, in: Circle()).padding(9)
                                        }
                                        Text(playlist.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                        Text("\(library.tracks(in: playlist).count) треков").font(.caption).foregroundStyle(.white.opacity(0.46))
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) { library.delete(playlist) } label: { Label("Удалить плейлист", systemImage: "trash") }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 125)
            }
            .background(Color(red: 0.025, green: 0.027, blue: 0.038))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingCreate = true } label: {
                        Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 36, height: 36).background(.white.opacity(0.09), in: Circle())
                    }
                }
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
    @State private var accentColor = Color(red: 0.40, green: 0.72, blue: 0.92)
    @GestureState private var horizontalDrag: CGFloat = 0
    @State private var dismissalOffset: CGFloat = 0
    @State private var isDismissing = false
    @State private var didDrag = false
    var togglePlayback: () -> Void
    var next: () -> Void
    var open: () -> Void
    var close: () -> Void

    private var progressFraction: CGFloat {
        guard progress.duration.isFinite, progress.duration > 0 else { return 0 }
        return CGFloat(min(max(progress.currentTime / progress.duration, 0), 1))
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 11) {
                Button {
                    // A drag must never be interpreted as a tap after the gesture ends.
                    guard !didDrag, !isDismissing else { return }
                    open()
                } label: {
                    HStack(spacing: 11) {
                        MiniArtwork(url: artworkURL)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.white.opacity(0.94))
                            Text(track.artist)
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(.white.opacity(0.56))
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
                        .foregroundStyle(accentColor)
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
                    Capsule().fill(accentColor)
                        .frame(width: geometry.size.width * progressFraction)
                }
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .preferredColorScheme(.dark)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(accentColor.opacity(0.24), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.30), radius: 14, y: 5)
        .shadow(color: accentColor.opacity(0.12), radius: 18, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .offset(x: isDismissing ? dismissalOffset : horizontalDrag)
        .opacity(isDismissing ? 0 : 1 - min(abs(horizontalDrag) / 420, 0.18))
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .local)
                .updating($horizontalDrag) { value, state, _ in
                    guard !isDismissing,
                          abs(value.translation.width) > abs(value.translation.height) else { return }
                    state = value.translation.width
                }
                .onChanged { value in
                    guard !isDismissing else { return }
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    if (abs(horizontal) > 12 && abs(horizontal) > abs(vertical))
                        || (vertical < -12 && abs(vertical) > abs(horizontal)) {
                        // Set this during the drag, before SwiftUI can deliver the
                        // child Button's release/tap action.
                        didDrag = true
                    }
                }
                .onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    let isHorizontalSwipe = abs(horizontal) > 90
                        && abs(horizontal) > abs(vertical) * 1.15

                    if isHorizontalSwipe, !isDismissing {
                        let direction: CGFloat = horizontal < 0 ? -1 : 1
                        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.86)) {
                            isDismissing = true
                            dismissalOffset = direction * 520
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                            close()
                        }
                    } else if vertical < -65 && abs(vertical) > abs(horizontal) * 1.15,
                              !isDismissing {
                        // Upward swipe is an intentional request to open the player.
                        open()
                    }

                    // SwiftUI may deliver the child Button action after the
                    // parent drag's onEnded callback. Keep the tap suppressed
                    // beyond both gesture resolution and the swipe-out animation.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                        didDrag = false
                    }
                }
        )
        .accessibilityHint("Смахни влево или вправо, чтобы остановить трек")
        .task(id: artworkURL) {
            let imageURL = artworkURL
            let image = await Task.detached(priority: .utility) {
                imageURL.flatMap { ArtworkImageCache.image(at: $0, maxPixelSize: 96) }
            }.value
            guard !Task.isCancelled else { return }
            accentColor = ArtworkPalette.averageColor(from: image)
        }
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
    let presentedTrack: Track
    @State private var showingQueue = false
    @State private var selectedArtwork: PhotosPickerItem?
    @State private var isScrubbing = false
    @State private var scrubTime: TimeInterval = 0
    @State private var accentColor = Color(red: 0.40, green: 0.72, blue: 0.92)

    private var visibleTrack: Track {
        player.currentTrack ?? presentedTrack
    }

    private var currentArtworkURL: URL? {
        library.artworkURL(for: visibleTrack)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ArtworkBackdrop(url: currentArtworkURL, accent: $accentColor)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 25) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("MIMUSIC")
                                    .font(.caption2.weight(.bold))
                                    .tracking(2.4)
                                    .foregroundStyle(.white.opacity(0.48))
                                Text("Сейчас играет")
                                    .font(.title2.bold())
                                    .tracking(-0.5)
                                    .foregroundStyle(.white)
                            }
                            Spacer()
                            Button { showingQueue = true } label: {
                                Image(systemName: "list.bullet")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.84))
                                    .frame(width: 43, height: 43)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 1))
                            }
                            .disabled(player.queueTracks.isEmpty)
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 24)

                        AlbumArtwork(track: visibleTrack, artworkURL: currentArtworkURL)
                            .frame(maxWidth: 340)
                            .aspectRatio(1, contentMode: .fit)
                            .padding(.horizontal, 25)
                            .frame(maxWidth: .infinity)
                            .shadow(color: accentColor.opacity(0.23), radius: 34, y: 16)
                            .animation(.easeInOut(duration: 0.65), value: player.currentTrack?.id)

                        if let track = player.currentTrack {
                            HStack(spacing: 18) {
                                PhotosPicker(selection: $selectedArtwork, matching: .images) {
                                    Label("Обложка", systemImage: "photo")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.62))
                                }
                                Button(role: .destructive) {
                                    library.updateArtwork(for: track, imageData: nil)
                                } label: {
                                    Label("Сбросить", systemImage: "arrow.uturn.backward")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.48))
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

                        HStack(alignment: .center, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(visibleTrack.title)
                                    .font(.title2.weight(.bold))
                                    .tracking(-0.55)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .foregroundStyle(.white)
                                Text(visibleTrack.artist)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .foregroundStyle(.white.opacity(0.58))
                                if !visibleTrack.album.isEmpty, visibleTrack.album != "Unknown Album" {
                                    Text(visibleTrack.album)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .foregroundStyle(.white.opacity(0.38))
                                }
                            }
                            Spacer(minLength: 0)
                            if let track = player.currentTrack {
                                Button {
                                    library.toggleFavorite(track)
                                } label: {
                                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                        .font(.system(size: 21, weight: .medium))
                                        .foregroundStyle(track.isFavorite ? accentColor : .white.opacity(0.68))
                                        .frame(width: 44, height: 44)
                                        .background(.white.opacity(0.07), in: Circle())
                                }
                                .buttonStyle(.plain)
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
                            .tint(accentColor)
                            .disabled(player.currentTrack == nil)

                            HStack {
                                Text(timeString(isScrubbing ? scrubTime : progress.currentTime))
                                Spacer()
                                Text("-" + timeString(max(0, progress.duration - (isScrubbing ? scrubTime : progress.currentTime))))
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.46))
                        }
                        .padding(.horizontal, 28)

                        HStack(spacing: 48) {
                            Button { player.previous() } label: {
                                Image(systemName: "backward.end.fill")
                                    .font(.system(size: 23, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .frame(width: 42, height: 54)
                            }
                            .disabled(player.currentTrack == nil)

                            Button { player.togglePlayback() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 27, weight: .bold))
                                    .foregroundStyle(.black)
                                    .offset(x: player.isPlaying ? 0 : 2)
                                    .frame(width: 76, height: 76)
                                    .background(.white.opacity(0.96), in: Circle())
                                    .shadow(color: accentColor.opacity(0.34), radius: 24, y: 7)
                            }
                            .disabled(player.currentTrack == nil)

                            Button { player.next() } label: {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 23, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .frame(width: 42, height: 54)
                            }
                            .disabled(player.currentTrack == nil)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 1)

                        HStack(spacing: 25) {
                            Button { player.toggleShuffle() } label: {
                                Image(systemName: "shuffle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(player.isShuffled ? accentColor : .white.opacity(0.45))
                            }
                            Button { player.cycleRepeatMode() } label: {
                                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.45) : accentColor)
                            }
                            Button { showingQueue = true } label: {
                                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                            .disabled(player.queueTracks.isEmpty)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 1)
                        .padding(.bottom, 34)
                    }
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(accentColor)
        .onChange(of: currentArtworkURL) { _ in
            // ArtworkBackdrop updates the sampled accent as the image changes.
        }
        .sheet(isPresented: $showingQueue) {
            PlaybackQueueView(player: player, library: library)
        }
        .presentationDragIndicator(.visible)
    }
}

private struct ArtworkBackdrop: View {
    let url: URL?
    @Binding var accent: Color
    @State private var artwork: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(red: 0.018, green: 0.02, blue: 0.03)
                if let artwork {
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .blur(radius: 72)
                        .overlay(Color.black.opacity(0.56))
                }
                Circle()
                    .fill(accent.opacity(0.28))
                    .frame(width: 310, height: 310)
                    .blur(radius: 100)
                    .offset(x: 100, y: -170)
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.18), location: 0),
                        .init(color: .black.opacity(0.56), location: 0.48),
                        .init(color: .black.opacity(0.94), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.8), value: accent)
        }
        .ignoresSafeArea()
        .task(id: url) {
            guard let url else {
                artwork = nil
                accent = Color(red: 0.40, green: 0.72, blue: 0.92)
                return
            }
            let image = await Task.detached(priority: .utility) {
                ArtworkImageCache.image(at: url, maxPixelSize: 480)
            }.value
            guard !Task.isCancelled else { return }
            artwork = image
            accent = ArtworkPalette.averageColor(from: image)
        }
    }
}

private enum ArtworkPalette {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let fallback = Color(red: 0.40, green: 0.72, blue: 0.92)

    static func averageColor(from image: UIImage?) -> Color {
        guard let image,
              let input = CIImage(image: image),
              let filter = CIFilter(name: "CIAreaAverage") else {
            return fallback
        }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: input.extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return fallback }

        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        let average = UIColor(
            red: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: 1
        )
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 1
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        // Neutral or almost-black covers need a restrained fallback accent;
        // otherwise boost the cover's own hue so the glow remains visible.
        guard saturation >= 0.12, brightness >= 0.12 else { return fallback }
        let vividness = min(0.78, max(0.42, saturation * 1.42))
        let glowBrightness = min(0.88, max(0.56, brightness * 1.18))
        return Color(
            hue: Double(hue),
            saturation: Double(vividness),
            brightness: Double(glowBrightness)
        )
    }
}

private struct PlaybackQueueView: View {
    @ObservedObject var player: PlayerEngine
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let current = player.currentTrack {
                        HStack(spacing: 13) {
                            ArtworkThumbnail(url: library.artworkURL(for: current), fallback: "waveform", prominentFallback: true, maxPixelSize: 144)
                                .frame(width: 62, height: 62)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                            Text("СЕЙЧАС ИГРАЕТ")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(current.title).font(.headline)
                            Text(current.artist).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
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
                                    ArtworkThumbnail(url: library.artworkURL(for: track), fallback: "waveform", prominentFallback: true, maxPixelSize: 128)
                                        .frame(width: 48, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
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
    @State private var showingPackageImport = false

    var body: some View {
        NavigationStack {
            List {
                Section("Медиатека") {
                    LabeledContent("Треков", value: "\(library.tracks.count)")
                    LabeledContent("Плейлистов", value: "\(library.playlists.count)")
                }
                Section("Виджеты") {
                    LabeledContent(
                        "Общий контейнер",
                        value: WidgetSharedStore.sharedContainerAvailable ? "Доступен" : "Недоступен"
                    )
                    LabeledContent(
                        "Общие настройки",
                        value: WidgetSharedStore.sharedDefaultsAvailable ? "Доступны" : "Недоступны"
                    )
                    LabeledContent(
                        "Проверка записи",
                        value: WidgetSharedStore.writeReadCheckPassed ? "Пройдена" : "Не пройдена"
                    )
                    Text("Если контейнер недоступен, проверь подпись приложения и расширения: оба должны иметь одну группу group.com.mifilll.mimusic.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Импорт из MiMusic Bot") {
                    Button { showingPackageImport = true } label: {
                        Label("Добавить музыку из ZIP-пакета", systemImage: "square.and.arrow.down")
                    }
                    Text("Импортирует новые треки и обложки, не удаляя и не заменяя существующую медиатеку. Повторно добавленные треки будут пропущены.")
                        .font(.caption).foregroundStyle(.secondary)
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
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.025, green: 0.027, blue: 0.038))
            .navigationTitle("Настройки")
            .fileExporter(isPresented: $showingBackupExport, document: ZIPFileDocument(url: backupURL),
                          contentType: .zip, defaultFilename: "MiMusic-Backup") { _ in }
            .fileImporter(isPresented: $showingBackupImport, allowedContentTypes: [.zip]) { result in
                switch result {
                case .success(let url): library.importBackup(from: url)
                case .failure(let error): print("ZIP restore picker failed: \(error)")
                }
            }
            .fileImporter(isPresented: $showingPackageImport, allowedContentTypes: [.zip]) { result in
                switch result {
                case .success(let url): library.importPackage(from: url)
                case .failure(let error): print("MiMusic package import failed: \\(error)")
                }
            }
            .alert("Импорт / восстановление библиотеки", isPresented: Binding(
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
