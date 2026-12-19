import Foundation

@main
enum TrackModelTests {
    static func main() throws {
        try testTrackCodableRoundTrip()
        try testPlaylistCodableRoundTrip()
        try testDefaultValuesAndIdentity()
        try testPlaybackQueueOrderAndNavigation()
        try testPlaybackQueueShufflePreservesCurrentAndContents()
        try testPlaybackQueueRepeatModes()
        try testPlaybackQueueEmptyAndMissingTrackAdvance()
        print("MiMusic model tests passed: 7 test groups")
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
}
