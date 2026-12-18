import Foundation

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var fileName: String
    var isFavorite: Bool
    var dateAdded: Date

    init(id: UUID = UUID(), title: String, artist: String = "Unknown Artist",
         album: String = "Unknown Album", duration: TimeInterval = 0,
         fileName: String, isFavorite: Bool = false, dateAdded: Date = .now) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.fileName = fileName
        self.isFavorite = isFavorite
        self.dateAdded = dateAdded
    }
}

struct MusicPlaylist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var dateCreated: Date

    init(id: UUID = UUID(), name: String, trackIDs: [UUID] = [], dateCreated: Date = .now) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.dateCreated = dateCreated
    }
}
