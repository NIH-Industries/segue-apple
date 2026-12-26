import Foundation

public struct Track: Identifiable, Hashable, Sendable {
    public var id: Int64
    /// The path below the collection's root, which is also its name in the bucket.
    public var key: String
    public var title: String
    public var artist: String
    public var album: String
    public var length: Double
    public var size: Int64
    public var mtime: Int64

    public init(id: Int64, key: String, title: String = "", artist: String = "", album: String = "",
                length: Double = 0, size: Int64 = 0, mtime: Int64 = 0) {
        self.id = id
        self.key = key
        self.title = title
        self.artist = artist
        self.album = album
        self.length = length
        self.size = size
        self.mtime = mtime
    }

    /// The folder it's in, which along with the album says which cover is its own.
    public var folder: String { (key as NSString).deletingLastPathComponent }

    static let playable: Set<String> = ["mp3", "m4a", "flac", "wav", "aac", "aif", "aiff"]

    /// iOS has no decoder for the odd wma or ogg.
    public var isPlayable: Bool { Track.playable.contains((key as NSString).pathExtension.lowercased()) }
}
