import AVFoundation
import Combine
import Foundation
import MediaPlayer

enum PlaybackPitchMode: String, CaseIterable, Identifiable {
    case preserve
    case varispeed

    var id: String { rawValue }
    var title: String {
        switch self {
        case .preserve: return "Сохранять тон"
        case .varispeed: return "Менять тон"
        }
    }

    var audioTimePitchAlgorithm: AVAudioTimePitchAlgorithm {
        switch self {
        case .preserve: return .spectral
        case .varispeed: return .varispeed
        }
    }
}

@MainActor
final class PlayerEngine: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var isShuffled = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var queueTracks: [Track] = []
    @Published private(set) var queueCurrentTrackID: UUID?
    @Published private(set) var queueCurrentPosition: Int?
    @Published var playbackRate: Float = 1.0 {
        didSet {
            UserDefaults.standard.set(playbackRate, forKey: PreferenceKey.playbackRate)
            if isPlaying { player.rate = playbackRate }
            updatePlaybackState()
        }
    }
    @Published var pitchMode: PlaybackPitchMode = .preserve {
        didSet {
            UserDefaults.standard.set(pitchMode.rawValue, forKey: PreferenceKey.pitchMode)
            applyPitchMode()
        }
    }

    private enum PreferenceKey {
        static let playbackRate = "MiMusic.playbackRate"
        static let pitchMode = "MiMusic.pitchMode"
        static let shuffle = "MiMusic.shuffle"
        static let repeatMode = "MiMusic.repeatMode"
    }

    private let player = AVPlayer()
    private var playbackQueue = PlaybackQueue()
    private var timeObserver: Any?
    private var fileURLProvider: ((Track) -> URL?)?
    var onTrackStarted: ((Track) -> Void)?
    var onListeningTime: ((Track, TimeInterval) -> Void)?
    private var previousProgressTime: TimeInterval?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: PreferenceKey.playbackRate) != nil {
            let savedRate = defaults.float(forKey: PreferenceKey.playbackRate)
            playbackRate = [0.75, 1.0, 1.25, 1.5, 2.0].contains(savedRate) ? savedRate : 1.0
        }
        pitchMode = PlaybackPitchMode(rawValue: defaults.string(forKey: PreferenceKey.pitchMode) ?? "") ?? .preserve
        isShuffled = defaults.bool(forKey: PreferenceKey.shuffle)
        repeatMode = RepeatMode(rawValue: defaults.string(forKey: PreferenceKey.repeatMode) ?? "") ?? .off
        configureAudioSession()
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let newTime = time.seconds.isFinite ? max(0, time.seconds) : 0
                if self.isPlaying, let previous = self.previousProgressTime {
                    let delta = newTime - previous
                    if delta > 0, delta <= 2.5, let track = self.currentTrack {
                        self.onListeningTime?(track, delta)
                    }
                }
                self.previousProgressTime = newTime
                self.currentTime = newTime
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
        playbackQueue.replace(with: tracks, startingAt: index)
        playbackQueue.repeatMode = repeatMode
        playbackQueue.setShuffle(isShuffled)
        isShuffled = playbackQueue.isShuffled
        fileURLProvider = fileURL
        playCurrent()
        refreshQueueSnapshot()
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
        guard playbackQueue.advance() != nil else {
            pause()
            return
        }
        playCurrent()
        refreshQueueSnapshot()
    }

    func previous() {
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        let previousTrack = playbackQueue.moveToPrevious()
        guard previousTrack != nil else { seek(to: 0); return }
        if previousTrack?.id == currentTrack?.id {
            seek(to: 0)
        } else {
            playCurrent()
        }
        refreshQueueSnapshot()
    }

    func toggleShuffle() {
        playbackQueue.toggleShuffle()
        isShuffled = playbackQueue.isShuffled
        UserDefaults.standard.set(isShuffled, forKey: PreferenceKey.shuffle)
        refreshQueueSnapshot()
    }

    func cycleRepeatMode() {
        playbackQueue.repeatMode.cycle()
        repeatMode = playbackQueue.repeatMode
        UserDefaults.standard.set(repeatMode.rawValue, forKey: PreferenceKey.repeatMode)
        refreshQueueSnapshot()
    }

    func playQueuedTrack(at position: Int) {
        guard playbackQueue.selectPlaybackPosition(position) != nil else { return }
        playCurrent()
        refreshQueueSnapshot()
    }

    func moveQueuedTrack(from source: Int, to destination: Int) {
        playbackQueue.movePlaybackTrack(from: source, to: destination)
        refreshQueueSnapshot()
    }

    func removeQueuedTrack(at position: Int) {
        let removedCurrent = playbackQueue.orderedTracks.indices.contains(position)
            && playbackQueue.orderedTracks[position].id == currentTrack?.id
        guard playbackQueue.removePlaybackTrack(at: position) != nil else { return }
        if removedCurrent {
            playCurrent()
        }
        refreshQueueSnapshot()
    }

    private func refreshQueueSnapshot() {
        queueTracks = playbackQueue.orderedTracks
        queueCurrentTrackID = playbackQueue.currentTrack?.id
        queueCurrentPosition = playbackQueue.currentPlaybackPosition
    }

    private func playCurrent(remainingAttempts: Int? = nil) {
        let attempts = remainingAttempts ?? playbackQueue.count
        guard attempts > 0, let track = playbackQueue.currentTrack else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            currentTrack = nil
            previousProgressTime = nil
            isPlaying = false
            currentTime = 0
            duration = 0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            updatePlaybackState()
            return
        }
        guard let url = fileURLProvider?(track), FileManager.default.fileExists(atPath: url.path) else {
            _ = playbackQueue.advance(forceNext: true)
            playCurrent(remainingAttempts: attempts - 1)
            return
        }
        currentTrack = track
        currentTime = 0
        previousProgressTime = 0
        duration = track.duration
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        applyPitchMode()
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updateNowPlaying(track)
        onTrackStarted?(track)
        refreshQueueSnapshot()
    }

    @objc private func itemEnded() {
        guard playbackQueue.advance() != nil else {
            isPlaying = false
            updatePlaybackState()
            return
        }
        playCurrent()
        refreshQueueSnapshot()
    }

    private func applyPitchMode() {
        player.currentItem?.audioTimePitchAlgorithm = pitchMode.audioTimePitchAlgorithm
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
