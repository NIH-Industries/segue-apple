import CryptoKit
import Foundation

/// Whole tracks kept on disk, the least recently played making way for new ones.
public actor TrackCache {
    private let directory: URL
    private let limit: Int64
    private let download: @Sendable (String) async throws -> URL

    public init(directory: URL, limit: Int64 = 5_000_000_000,
                download: @escaping @Sendable (String) async throws -> URL) throws {
        self.directory = directory
        self.limit = limit
        self.download = download
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func file(for track: Track) async throws -> URL {
        let file = directory.appending(path: TrackCache.name(for: track))
        if !FileManager.default.fileExists(atPath: file.path) {
            let temporary = try await download(track.key)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: temporary, to: file)
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        trim(keeping: file.lastPathComponent)
        return file
    }

    /// A copy for the caller to keep, if it's here. It takes no more room until one of them goes.
    public func copy(of track: Track) -> URL? {
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: directory.appending(path: TrackCache.name(for: track)), to: copy)
            return copy
        } catch {
            return nil
        }
    }

    /// Hashed, since a key can be longer than a file name may be. The size and
    /// time are part of it so a file that has been retagged is fetched again.
    static func name(for track: Track) -> String {
        let hash = SHA256.hash(data: Data("\(track.key)|\(track.size)|\(track.mtime)".utf8))
        return hash.map { String(format: "%02x", $0) }.joined() + "." + (track.key as NSString).pathExtension.lowercased()
    }

    private func trim(keeping name: String) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        var held = files.compactMap { file -> (url: URL, date: Date, size: Int64)? in
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
            return (file, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }
        held.sort { $0.date < $1.date }
        var total = held.reduce(0) { $0 + $1.size }
        for file in held where total > limit && file.url.lastPathComponent != name {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }
}
