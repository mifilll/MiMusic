import Foundation

struct Track: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var fileName: String
    var artworkFileName: String?
    var isFavorite: Bool
    var dateAdded: Date

    init(id: UUID = UUID(), title: String, artist: String = "Unknown Artist",
         album: String = "Unknown Album", duration: TimeInterval = 0,
         fileName: String, artworkFileName: String? = nil, isFavorite: Bool = false, dateAdded: Date = .now) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.fileName = fileName
        self.artworkFileName = artworkFileName
        self.isFavorite = isFavorite
        self.dateAdded = dateAdded
    }
}

struct MusicPlaylist: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var dateCreated: Date
    var author: String?
    var artworkFileName: String?

    init(id: UUID = UUID(), name: String, trackIDs: [UUID] = [], dateCreated: Date = .now,
         author: String? = nil, artworkFileName: String? = nil) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.dateCreated = dateCreated
        self.author = author
        self.artworkFileName = artworkFileName
    }
}
