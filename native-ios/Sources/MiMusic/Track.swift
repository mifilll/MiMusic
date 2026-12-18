import Foundation

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var fileName: String
    var isFavorite: Bool

    init(id: UUID = UUID(), title: String, artist: String = "Unknown Artist",
         album: String = "Unknown Album", duration: TimeInterval = 0,
         fileName: String, isFavorite: Bool = false) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.fileName = fileName
        self.isFavorite = isFavorite
    }
}
