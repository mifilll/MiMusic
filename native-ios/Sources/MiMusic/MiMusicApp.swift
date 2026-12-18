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
                NavigationStack {
                    List {
                        ForEach(library.filteredTracks) { track in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(track.title).font(.headline)
                                    Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    library.toggleFavorite(track)
                                } label: {
                                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                }
                                .buttonStyle(.plain)
                                Button {
                                    player.play(library.tracks, startingAt: library.tracks.firstIndex(of: track) ?? 0,
                                                fileURL: library.fileURL)
                                } label: {
                                    Image(systemName: "play.fill")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .searchable(text: $library.searchText)
                    .navigationTitle("MiMusic")
                    .toolbar {
                        Button { showingImporter = true } label: { Image(systemName: "plus") }
                    }
                    .fileImporter(isPresented: $showingImporter,
                                  allowedContentTypes: [.audio, .mp3, .mpeg4Audio],
                                  allowsMultipleSelection: true) { result in
                        if case .success(let urls) = result { library.importFiles(urls) }
                    }
                }
                .tabItem { Label("Library", systemImage: "music.note.list") }

                NowPlayingView(player: player)
                    .tabItem { Label("Playing", systemImage: "play.circle") }
            }
            .preferredColorScheme(.dark)
        }
    }
}

struct NowPlayingView: View {
    @ObservedObject var player: PlayerEngine

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "waveform")
                .font(.system(size: 88))
                .foregroundStyle(.tint)
            Text(player.currentTrack?.title ?? "Nothing playing")
                .font(.title2.bold())
            Text(player.currentTrack?.artist ?? "Choose a track from Library")
                .foregroundStyle(.secondary)
            Slider(value: Binding(
                get: { player.currentTime },
                set: { player.seek(to: $0) }
            ), in: 0...max(player.duration, 1))
            HStack {
                Button { player.togglePlayback() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.largeTitle)
                }
            }
            Picker("Speed", selection: $player.playbackRate) {
                Text("0.75×").tag(Float(0.75))
                Text("1×").tag(Float(1))
                Text("1.25×").tag(Float(1.25))
                Text("1.5×").tag(Float(1.5))
                Text("2×").tag(Float(2))
            }
            .pickerStyle(.segmented)
            Spacer()
        }
        .padding()
    }
}
