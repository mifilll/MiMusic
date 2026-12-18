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
        didSet {
            if isPlaying { player.rate = playbackRate }
            updatePlaybackState()
        }
    }

    private let player = AVPlayer()
    private var queue: [Track] = []
    private var currentIndex = 0
    private var timeObserver: Any?
    private var fileURLProvider: ((Track) -> URL?)?
    var onTrackStarted: ((Track) -> Void)?

    init() {
        configureAudioSession()
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? max(0, time.seconds) : 0
                if let itemDuration = self.player.currentItem?.duration.seconds,
                   itemDuration.isFinite && itemDuration > 0 {
                    self.duration = itemDuration
                }
                self.updatePlaybackState()
            }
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

    func play(_ tracks: [Track], startingAt index: Int = 0, fileURL: @escaping (Track) -> URL?) {
        guard !tracks.isEmpty, tracks.indices.contains(index) else { return }
        queue = tracks
        currentIndex = index
        fileURLProvider = fileURL
        playCurrent()
    }

    func togglePlayback() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player.pause()
        isPlaying = false
        updatePlaybackState()
    }

    func resume() {
        guard currentTrack != nil else { return }
        if duration > 0, currentTime >= duration - 0.25 {
            player.seek(to: .zero) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.currentTrack != nil else { return }
                    self.player.playImmediately(atRate: self.playbackRate)
                    self.isPlaying = true
                    self.currentTime = 0
                    self.updatePlaybackState()
                }
            }
            return
        }
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updatePlaybackState()
    }

    func seek(to seconds: TimeInterval) {
        let target = CMTime(seconds: max(0, min(seconds, duration)), preferredTimescale: 600)
        player.seek(to: target)
    }

    func next() {
        guard currentIndex + 1 < queue.count else { pause(); return }
        currentIndex += 1
        playCurrent()
    }

    func previous() {
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard currentIndex > 0 else { seek(to: 0); return }
        currentIndex -= 1
        playCurrent()
    }

    private func playCurrent(remainingAttempts: Int? = nil) {
        let attempts = remainingAttempts ?? queue.count
        guard attempts > 0, queue.indices.contains(currentIndex) else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            currentTrack = nil
            isPlaying = false
            currentTime = 0
            duration = 0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            updatePlaybackState()
            return
        }
        let track = queue[currentIndex]
        guard let url = fileURLProvider?(track), FileManager.default.fileExists(atPath: url.path) else {
            currentIndex += 1
            playCurrent(remainingAttempts: attempts - 1)
            return
        }
        currentTrack = track
        currentTime = 0
        duration = track.duration
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updateNowPlaying(track)
        onTrackStarted?(track)
    }

    @objc private func itemEnded() {
        guard currentIndex + 1 < queue.count else {
            isPlaying = false
            updatePlaybackState()
            return
        }
        currentIndex += 1
        playCurrent()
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
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }; return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }; return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updatePlaybackState() {
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        if var info = MPNowPlayingInfoCenter.default().nowPlayingInfo {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
            info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    private func updateNowPlaying(_ track: Track) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: playbackRate
        ]
        MPNowPlayingInfoCenter.default().playbackState = .playing
    }
}
