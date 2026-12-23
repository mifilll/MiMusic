import Foundation

@main
enum TrackModelTests {
    static func main() throws {
        try testTrackCodableRoundTrip()
        try testLegacyTrackWithoutArtworkStillDecodes()
        try testPlaylistCodableRoundTrip()
        try testDefaultValuesAndIdentity()
        try testPlaybackQueueOrderAndNavigation()
        try testPlaybackQueueShufflePreservesCurrentAndContents()
        try testPlaybackQueueRepeatModes()
        try testPlaybackQueueEmptyAndMissingTrackAdvance()
        try testPlaybackQueueReorderingPreservesCurrentTrack()
        print("MiMusic model tests passed: 9 test groups")
    }

    private static func testTrackCodableRoundTrip() throws {
        let original = Track(
            title: "Night Drive",
            artist: "MiMusic Test",
            album: "CI Collection",
            duration: 187.5,
            fileName: "sample-track.m4a",
            isFavorite: true,
            dateAdded: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        precondition(decoded == original, "Track must survive JSON encode/decode")
        precondition(decoded.isFavorite, "Favorite state must be preserved")
        precondition(decoded.duration == 187.5, "Track duration must be preserved")
    }

    private static func testLegacyTrackWithoutArtworkStillDecodes() throws {
        let legacy = """
        {
          "id": "00000000-0000-0000-0000-000000000001",
          "title": "Legacy Track",
          "artist": "Legacy Artist",
          "album": "Legacy Album",
          "duration": 120,
          "fileName": "legacy.mp3",
          "isFavorite": false,
          "dateAdded": 1700000000
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(Track.self, from: legacy)
        precondition(decoded.title == "Legacy Track", "Legacy library entries must remain readable")
        precondition(decoded.artworkFileName == nil, "Artwork must remain optional for old libraries")
    }

    private static func testPlaylistCodableRoundTrip() throws {
        let first = UUID()
        let second = UUID()
        let original = MusicPlaylist(
            name: "Road Trip",
            trackIDs: [first, second],
            dateCreated: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(MusicPlaylist.self, from: data)
        precondition(decoded == original, "Playlist must survive JSON encode/decode")
        precondition(decoded.trackIDs == [first, second], "Playlist order must be preserved")
    }

    private static func testDefaultValuesAndIdentity() throws {
        let first = Track(title: "One", fileName: "one.mp3")
        let second = Track(title: "Two", fileName: "two.mp3")
        precondition(first.id != second.id, "New tracks must receive unique IDs")
        precondition(first.artist == "Unknown Artist", "Default artist must be set")
        precondition(first.album == "Unknown Album", "Default album must be set")
        precondition(!first.isFavorite, "New tracks must not start as favorites")

        let playlist = MusicPlaylist(name: "Empty")
        precondition(playlist.trackIDs.isEmpty, "New playlists must start empty")
    }

    private static func testPlaybackQueueOrderAndNavigation() throws {
        let tracks = makeTracks(3)
        var queue = PlaybackQueue()
        queue.replace(with: tracks, startingAt: 1)
        precondition(queue.currentTrack == tracks[1], "Queue must start at requested index")
        precondition(queue.advance() == tracks[2], "Next must advance in original order")
        precondition(queue.advance() == nil, "Repeat-off queue must stop at the end")
        precondition(queue.currentTrack == tracks[2],
                     "Queue must keep the last track selected after reaching the end")
        precondition(queue.moveToPrevious() == tracks[1],
                     "Previous must remain available after the final track ends")
        precondition(queue.advance() == tracks[2],
                     "Next must return to the final track after moving back")
        precondition(queue.advance() == nil,
                     "Next at the final track must stop without clearing the selection")
    }

    private static func testPlaybackQueueShufflePreservesCurrentAndContents() throws {
        let tracks = makeTracks(5)
        var queue = PlaybackQueue()
        queue.replace(with: tracks, startingAt: 2)
        queue.setShuffle(true)
        precondition(queue.currentTrack == tracks[2], "Shuffle must keep the current track")
        var playedIDs: [UUID] = [queue.currentTrack!.id]
        for _ in 0..<4 {
            guard let next = queue.advance() else { preconditionFailure("Shuffle ended too early") }
            playedIDs.append(next.id)
        }
        precondition(Set(playedIDs) == Set(tracks.map(\.id)), "Shuffle must play every track exactly once")
        precondition(playedIDs.count == Set(playedIDs).count, "Shuffle must not duplicate tracks")
        queue.setShuffle(false)
        precondition(!queue.isShuffled, "Shuffle must be switchable off")
    }

    private static func testPlaybackQueueRepeatModes() throws {
        let tracks = makeTracks(2)
        var queue = PlaybackQueue()
        queue.replace(with: tracks, startingAt: 0)
        queue.repeatMode = .one
        precondition(queue.advance() == tracks[0], "Repeat-one must replay the current track")
        queue.repeatMode = .all
        precondition(queue.advance() == tracks[1], "Repeat-all must continue to the next track")
        precondition(queue.advance() == tracks[0], "Repeat-all must wrap to the first track")
        queue.repeatMode = .off
        precondition(queue.advance() == tracks[1], "Repeat-off must continue in order")
        precondition(queue.advance() == nil, "Repeat-off must stop at the end")
    }

    private static func testPlaybackQueueEmptyAndMissingTrackAdvance() throws {
        var queue = PlaybackQueue()
        queue.replace(with: [], startingAt: 0)
        precondition(queue.currentTrack == nil, "Empty queue must have no current track")
        let tracks = makeTracks(2)
        queue.replace(with: tracks, startingAt: 0)
        queue.repeatMode = .one
        precondition(queue.advance(forceNext: true) == tracks[1],
                     "Missing track must be skippable even in repeat-one mode")
    }

    private static func testPlaybackQueueReorderingPreservesCurrentTrack() throws {
        let tracks = makeTracks(4)
        var queue = PlaybackQueue()
        queue.replace(with: tracks, startingAt: 2)
        queue.movePlaybackTrack(from: 0, to: 4)
        precondition(queue.orderedTracks == [tracks[1], tracks[2], tracks[3], tracks[0]],
                     "Moving the first item to the end must update playback order")
        precondition(queue.currentTrack == tracks[2],
                     "Reordering must not change the currently selected track")
        precondition(queue.currentPlaybackPosition == 1,
                     "Current playback position must follow the selected track")
        queue.movePlaybackTrack(from: 1, to: 0)
        precondition(queue.orderedTracks.first == tracks[2],
                     "Moving an item to the beginning must be supported")
        precondition(queue.currentTrack == tracks[2],
                     "Current track must remain selected after another move")
    }

    private static func makeTracks(_ count: Int) -> [Track] {
        (0..<count).map { index in
            Track(title: "Track \\(index)", fileName: "track-\\(index).m4a")
        }
    }

}
