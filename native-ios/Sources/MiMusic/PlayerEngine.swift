import AVFoundation
import Combine
import Foundation
import MediaPlayer

@MainActor
final class PlayerEngine: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var playbackRate: Float = 1.0 {
        didSet { if isPlaying { player.rate = playbackRate } }
    }

    private let player = AVPlayer()
    private var queue: [Track] = []
    private var currentIndex = 0
    private var timeObserver: Any?

    init() {
        configureAudioSession()
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in self?.currentTime = time.seconds.isFinite ? time.seconds : 0 }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(itemEnded),
            name: .AVPlayerItemDidPlayToEndTime, object: nil
        )
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        NotificationCenter.default.removeObserver(self)
    }

    func play(_ tracks: [Track], startingAt index: Int = 0, fileURL: (Track) -> URL?) {
        guard !tracks.isEmpty, tracks.indices.contains(index) else { return }
        queue = tracks
        currentIndex = index
        playCurrent(fileURL: fileURL)
    }

    func togglePlayback() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player.pause()
        isPlaying = false
        MPNowPlayingInfoCenter.default().playbackState = .paused
    }

    func resume() {
        guard currentTrack != nil else { return }
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        MPNowPlayingInfoCenter.default().playbackState = .playing
    }

    func seek(to seconds: TimeInterval) {
        let target = CMTime(seconds: max(0, min(seconds, duration)), preferredTimescale: 600)
        player.seek(to: target)
    }

    func next(fileURL: (Track) -> URL?) {
        guard currentIndex + 1 < queue.count else { pause(); return }
        currentIndex += 1
        playCurrent(fileURL: fileURL)
    }

    private func playCurrent(fileURL: (Track) -> URL?) {
        let track = queue[currentIndex]
        guard let url = fileURL(track) else { return }
        currentTrack = track
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        duration = track.duration
        updateNowPlaying(track)
    }

    @objc private func itemEnded() {
        guard currentIndex + 1 < queue.count else { isPlaying = false; return }
        currentIndex += 1
        let track = queue[currentIndex]
        guard let root = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ) else { return }
        let url = root.appendingPathComponent("Audio", isDirectory: true)
            .appendingPathComponent(track.fileName)
        playCurrent(fileURL: { _ in url })
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { print("Audio session setup failed: \(error)") }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }; return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }; return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }; return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying(_ track: Track) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: playbackRate
        ]
    }
}
