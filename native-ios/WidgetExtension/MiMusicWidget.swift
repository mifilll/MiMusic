import SwiftUI
import UIKit
import WidgetKit


private extension View {
    @ViewBuilder
    func miMusicWidgetBackground() -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(for: .widget) {
                Color(red: 0.025, green: 0.027, blue: 0.038)
            }
        } else {
            background(Color(red: 0.025, green: 0.027, blue: 0.038))
        }
    }
}

private struct MiMusicWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

private struct MiMusicWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MiMusicWidgetEntry {
        MiMusicWidgetEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (MiMusicWidgetEntry) -> Void) {
        completion(MiMusicWidgetEntry(date: .now, snapshot: WidgetSharedStore.loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MiMusicWidgetEntry>) -> Void) {
        let entry = MiMusicWidgetEntry(date: .now, snapshot: WidgetSharedStore.loadSnapshot())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

struct MiMusicNowPlayingWidget: Widget {
    let kind = "MiMusicNowPlayingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MiMusicWidgetProvider()) { entry in
            NowPlayingWidgetView(snapshot: entry.snapshot)
                .miMusicWidgetBackground()
        }
        .configurationDisplayName("Сейчас играет")
        .description("Текущий трек и обложка MiMusic.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryCircular, .accessoryRectangular, .accessoryInline
        ])
    }
}

struct MiMusicFavoritesWidget: Widget {
    let kind = "MiMusicFavoritesWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MiMusicWidgetProvider()) { entry in
            FavoritesWidgetView(snapshot: entry.snapshot)
                .background(Color(red: 0.025, green: 0.027, blue: 0.038))
        }
        .configurationDisplayName("Избранное MiMusic")
        .description("Быстрый доступ к любимым трекам.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct MiMusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        MiMusicNowPlayingWidget()
        MiMusicFavoritesWidget()
    }
}

private struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Text(snapshot.currentTrack.map { "\($0.title) · \($0.artist)" } ?? "Открой MiMusic")
            case .accessoryCircular:
                Image(systemName: snapshot.currentTrack == nil ? "music.note" : (snapshot.isPlaying ? "waveform" : "pause.fill"))
                    .font(.system(size: 17, weight: .semibold))
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot.isPlaying ? "СЕЙЧАС ИГРАЕТ" : "MIMUSIC")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(1)
                        .opacity(0.7)
                    Text(snapshot.currentTrack?.title ?? "Открой MiMusic")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(snapshot.currentTrack?.artist ?? "Твоя музыка рядом")
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .opacity(0.7)
                }
            case .systemSmall:
                smallLayout
            case .systemLarge:
                largeLayout
            default:
                mediumLayout
            }
        }
        .widgetURL(URL(string: "mimusic://now-playing"))
    }

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 7) {
            artwork(for: snapshot.currentTrack)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomLeading) {
                    LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snapshot.currentTrack?.title ?? "MiMusic")
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                        Text(snapshot.currentTrack?.artist ?? "Твоя музыка")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .opacity(0.76)
                    }
                    .padding(9)
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            HStack(spacing: 5) {
                Circle().fill(snapshot.isPlaying ? Color.green : Color.white.opacity(0.4)).frame(width: 5, height: 5)
                Text(snapshot.currentTrack == nil ? "Открой приложение" : (snapshot.isPlaying ? "Играет" : "На паузе"))
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
                    .opacity(0.7)
            }
        }
        .padding(3)
    }

    private var mediumLayout: some View {
        HStack(spacing: 12) {
            artwork(for: snapshot.currentTrack)
                .frame(width: 94, height: 94)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text("MIMUSIC · NOW PLAYING")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(0.55))
                Text(snapshot.currentTrack?.title ?? "Твоя музыка")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .lineLimit(2)
                Text(snapshot.currentTrack?.artist ?? "Добавь музыку в медиатеку")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Label(snapshot.currentTrack == nil ? "Открой MiMusic" : (snapshot.isPlaying ? "Сейчас звучит" : "На паузе"),
                      systemImage: snapshot.isPlaying ? "waveform" : "music.note")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
            }
            Spacer(minLength: 0)
        }
        .padding(4)
    }

    private var largeLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("MIMUSIC")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Image(systemName: snapshot.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(.white.opacity(0.7))
            }
            artwork(for: snapshot.currentTrack)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text(snapshot.currentTrack?.title ?? "Твоя музыка")
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .lineLimit(1)
            Text(snapshot.currentTrack?.artist ?? "Открой MiMusic и включи трек")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
        }
        .padding(5)
    }

    @ViewBuilder
    private func artwork(for item: WidgetTrackItem?) -> some View {
        if let item, let url = WidgetSharedStore.artworkURL(for: item),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.18, green: 0.28, blue: 0.39), Color(red: 0.07, green: 0.09, blue: 0.14)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Image(systemName: "waveform")
                    .font(.system(size: 38, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

private struct FavoritesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    private var items: [WidgetTrackItem] {
        Array(snapshot.favorites.prefix(family == .systemSmall ? 4 : 6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("ИЗБРАННОЕ", systemImage: "heart.fill")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.72))
                Spacer()
                Text("\(snapshot.favorites.count)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            if items.isEmpty {
                Spacer()
                Text("Добавляй любимые треки в избранное")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: family == .systemSmall ? 2 : 3), spacing: 7) {
                    ForEach(items) { item in
                        Group {
                            if let url = WidgetSharedStore.artworkURL(for: item),
                               let image = UIImage(contentsOfFile: url.path) {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.08))
                                    .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.55)))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
        .padding(4)
        .widgetURL(URL(string: "mimusic://favorites"))
    }
}
