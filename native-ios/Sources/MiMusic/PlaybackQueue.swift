import Foundation

enum RepeatMode: String, CaseIterable, Codable {
    case off
    case all
    case one

    var title: String {
        switch self {
        case .off: return "Выкл."
        case .all: return "Все"
        case .one: return "Трек"
        }
    }

    mutating func cycle() {
        switch self {
        case .off: self = .all
        case .all: self = .one
        case .one: self = .off
        }
    }
}

/// Keeps the user's original queue order separate from the order used for playback.
struct PlaybackQueue {
    private(set) var tracks: [Track] = []
    private(set) var currentIndex: Int?
    private(set) var isShuffled = false
    var repeatMode: RepeatMode = .off

    private var playbackOrder: [Int] = []
    private var playbackPosition: Int?

    var currentTrack: Track? {
        guard let currentIndex, tracks.indices.contains(currentIndex) else { return nil }
        return tracks[currentIndex]
    }

    var count: Int { tracks.count }
    var orderedTracks: [Track] { playbackOrder.map { tracks[$0] } }
    var currentPlaybackPosition: Int? { playbackPosition }

    @discardableResult
    mutating func selectPlaybackPosition(_ position: Int) -> Track? {
        guard playbackOrder.indices.contains(position) else { return nil }
        playbackPosition = position
        currentIndex = playbackOrder[position]
        return currentTrack
    }

    mutating func movePlaybackTrack(from source: Int, to destination: Int) {
        guard playbackOrder.indices.contains(source),
              (0...playbackOrder.count).contains(destination),
              source != destination,
              source != destination - 1 else { return }

        let currentTrackIndex = currentIndex
        let moved = playbackOrder.remove(at: source)
        let insertionIndex = source < destination ? destination - 1 : destination
        playbackOrder.insert(moved, at: insertionIndex)

        if let currentTrackIndex {
            playbackPosition = playbackOrder.firstIndex(of: currentTrackIndex)
        }
    }

    @discardableResult
    mutating func removePlaybackTrack(at position: Int) -> Track? {
        guard playbackOrder.indices.contains(position) else { return nil }
        let removedIndex = playbackOrder.remove(at: position)
        let removedTrack = tracks.remove(at: removedIndex)
        playbackOrder = playbackOrder.map { $0 > removedIndex ? $0 - 1 : $0 }

        guard !tracks.isEmpty else {
            currentIndex = nil
            playbackPosition = nil
            return removedTrack
        }

        if let oldCurrent = currentIndex {
            if oldCurrent == removedIndex {
                let replacementPosition = min(position, playbackOrder.count - 1)
                playbackPosition = replacementPosition
                currentIndex = playbackOrder[replacementPosition]
            } else {
                let adjustedCurrent = oldCurrent > removedIndex ? oldCurrent - 1 : oldCurrent
                currentIndex = adjustedCurrent
                playbackPosition = playbackOrder.firstIndex(of: adjustedCurrent)
            }
        }
        return removedTrack
    }
    var isEmpty: Bool { tracks.isEmpty }

    mutating func replace(with tracks: [Track], startingAt index: Int) {
        guard !tracks.isEmpty, tracks.indices.contains(index) else {
            self.tracks = []
            currentIndex = nil
            playbackOrder = []
            playbackPosition = nil
            isShuffled = false
            return
        }

        self.tracks = tracks
        currentIndex = index
        playbackOrder = Array(tracks.indices)
        playbackPosition = index
        isShuffled = false
    }

    mutating func setShuffle(_ enabled: Bool) {
        guard enabled != isShuffled, let currentIndex else { return }
        isShuffled = enabled

        if enabled {
            let remaining = tracks.indices.filter { $0 != currentIndex }.shuffled()
            playbackOrder = [currentIndex] + remaining
            playbackPosition = 0
        } else {
            playbackOrder = Array(tracks.indices)
            playbackPosition = currentIndex
        }
    }

    mutating func toggleShuffle() {
        setShuffle(!isShuffled)
    }

    /// Advances according to repeat settings. forceNext is used to skip a missing file,
    /// even when repeat-one is enabled.
    @discardableResult
    mutating func advance(forceNext: Bool = false) -> Track? {
        guard !tracks.isEmpty,
              let position = playbackPosition,
              !playbackOrder.isEmpty else { return nil }

        if repeatMode == .one && !forceNext {
            return currentTrack
        }

        let nextPosition = position + 1
        if nextPosition < playbackOrder.count {
            playbackPosition = nextPosition
        } else if repeatMode == .all {
            playbackPosition = 0
        } else {
            // Keep the final track selected when repeat is off.
            // This preserves the mini-player and allows the user to go back.
            return nil
        }

        currentIndex = playbackOrder[playbackPosition!]
        return currentTrack
    }

    @discardableResult
    mutating func moveToPrevious() -> Track? {
        guard let position = playbackPosition, position > 0 else { return currentTrack }
        playbackPosition = position - 1
        currentIndex = playbackOrder[playbackPosition!]
        return currentTrack
    }
}
