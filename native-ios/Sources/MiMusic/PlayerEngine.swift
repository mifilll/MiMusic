import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit

@MainActor
final class PlayerProgress: ObservableObject {
    @Published fileprivate(set) var currentTime: TimeInterval = 0
    @Published fileprivate(set) var duration: TimeInterval = 0
}

@MainActor
final class PlayerEngine: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    let progress = PlayerProgress()
    var currentTime: TimeInterval {
        get { progress.currentTime }
        set { progress.currentTime = newValue }
    }
    var duration: TimeInterval {
        get { progress.duration }
        set { progress.duration = newValue }
    }
    @Published private(set) var isShuffled = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var queueTracks: [Track] = []
    @Published private(set) var queueCurrentTrackID: UUID?
    @Published private(set) var queueCurrentPosition: Int?
    private enum PreferenceKey {
        static let shuffle = "MiMusic.shuffle"
        static let repeatMode = "MiMusic.repeatMode"
    }

    private let player = AVPlayer()
    private var playbackQueue = PlaybackQueue()
    private var timeObserver: Any?
    private var remoteCommandTargets: [(command: MPRemoteCommand, target: Any)] = []
    private var fileURLProvider: ((Track) -> URL?)?
    var onTrackStarted: ((Track) -> Void)?
    var onArtworkRequested: ((Track) -> UIImage?)?
    var onListeningTime: ((Track, TimeInterval) -> Void)?
    private var previousProgressTime: TimeInterval?
    private var lastNowPlayingInfoUpdate: TimeInterval = 0
    private var isSeekingInteractively = false

    init() {
        let defaults = UserDefaults.standard
        isShuffled = defaults.bool(forKey: PreferenceKey.shuffle)
        repeatMode = RepeatMode(rawValue: defaults.string(forKey: PreferenceKey.repeatMode) ?? "") ?? .off
        configureAudioSession()
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            // The observer is explicitly delivered on the main queue, which is
            // the MainActor executor. Update synchronously instead of enqueueing
            // a new Task four times per second.
            MainActor.assumeIsolated {
                self?.handlePeriodicTimeUpdate(time)
            }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(itemEnded),
            name: .AVPlayerItemDidPlayToEndTime, object: nil
        )
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        for registration in remoteCommandTargets {
            registration.command.removeTarget(registration.target)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private func handlePeriodicTimeUpdate(_ time: CMTime) {
        let newTime = time.seconds.isFinite ? max(0, time.seconds) : 0
        if isPlaying, let previous = previousProgressTime {
            let delta = newTime - previous
            if delta > 0, delta <= 2.5, let track = currentTrack {
                onListeningTime?(track, delta)
            }
        }
        previousProgressTime = newTime
        if !isSeekingInteractively {
            currentTime = newTime
        }
        if let itemDuration = player.currentItem?.duration.seconds,
           itemDuration.isFinite && itemDuration > 0 {
            duration = itemDuration
        }
        if abs(newTime - lastNowPlayingInfoUpdate) >= 1.0 {
            lastNowPlayingInfoUpdate = newTime
            updatePlaybackState()
        }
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

    func stopCurrentTrack() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentTrack = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        previousProgressTime = nil
        lastNowPlayingInfoUpdate = 0
        playbackQueue.replace(with: [], startingAt: 0)
        refreshQueueSnapshot()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func resume() {
        guard currentTrack != nil else { return }
        if duration > 0, currentTime >= duration - 0.25 {
            player.seek(to: .zero) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.currentTrack != nil else { return }
                    self.player.playImmediately(atRate: 1.0)
                    self.isPlaying = true
                    self.currentTime = 0
                    self.updatePlaybackState()
                }
            }
            return
        }
        player.playImmediately(atRate: 1.0)
        isPlaying = true
        updatePlaybackState()
    }

    func seek(to seconds: TimeInterval) {
        let target = CMTime(seconds: max(0, min(seconds, duration)), preferredTimescale: 600)
        let tolerance = CMTime(seconds: 0.15, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor in
                guard let self, !self.isSeekingInteractively else { return }
                self.currentTime = target.seconds
                self.previousProgressTime = target.seconds
                self.updatePlaybackState()
            }
        }
    }

    func beginInteractiveSeek() {
        isSeekingInteractively = true
    }

    func endInteractiveSeek(at seconds: TimeInterval) {
        let target = CMTime(seconds: max(0, min(seconds, duration)), preferredTimescale: 600)
        let tolerance = CMTime(seconds: 0.15, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            Task { @MainActor in
                guard let self else { return }
                self.isSeekingInteractively = false
                let resolvedTime = finished ? target.seconds : max(0, self.player.currentTime().seconds)
                self.currentTime = resolvedTime.isFinite ? resolvedTime : 0
                self.previousProgressTime = self.currentTime
                self.updatePlaybackState()
            }
        }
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
        // During playback, the first press restarts the current track.
        // At the end of a track, however, Previous must navigate to the
        // preceding queue item instead of repeatedly seeking the ended item.
        let hasReachedEnd = duration > 0 && currentTime >= duration - 0.5
        if currentTime > 3 && !hasReachedEnd {
            seek(to: 0)
            return
        }

        let previousTrack = playbackQueue.moveToPrevious()
        guard let previousTrack else {
            seek(to: 0)
            if !isPlaying { resume() }
            return
        }

        if previousTrack.id == currentTrack?.id {
            seek(to: 0)
            if !isPlaying { resume() }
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
        player.playImmediately(atRate: 1.0)
        isPlaying = true
        lastNowPlayingInfoUpdate = currentTime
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

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { print("Audio session setup failed: \(error)") }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        let playTarget = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        remoteCommandTargets.append((center.playCommand, playTarget))

        let pauseTarget = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        remoteCommandTargets.append((center.pauseCommand, pauseTarget))

        let toggleTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        remoteCommandTargets.append((center.togglePlayPauseCommand, toggleTarget))

        let nextTarget = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        remoteCommandTargets.append((center.nextTrackCommand, nextTarget))

        let previousTarget = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        remoteCommandTargets.append((center.previousTrackCommand, previousTarget))

        let positionTarget = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
        remoteCommandTargets.append((center.changePlaybackPositionCommand, positionTarget))
    }

    private func updatePlaybackState() {
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        if var info = MPNowPlayingInfoCenter.default().nowPlayingInfo {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
            info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    private func updateNowPlaying(_ track: Track) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
        if let image = onArtworkRequested?(track) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = .playing
    }
}
