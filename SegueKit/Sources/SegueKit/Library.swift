import Foundation
import SQLite3

/// Reads a snapshot of segue's library.db. Never writes to it.
public final class Library: @unchecked Sendable {
    public struct Failure: Error, LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    /// A database and what was found in it, closed once nothing uses it.
    private final class Connection {
        var db: OpaquePointer?
        var hasCovers = false
        /// A library that segue quality has never been run on has nowhere to keep it.
        var hasQuality = false

        /// The covers are a database of their own, which segue covers makes.
        init(url: URL, covers: URL?) throws {
            // Immutable, since nothing writes to these once they are in place.
            guard sqlite3_open_v2(url.absoluteString + "?immutable=1", &db,
                                  SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
                sqlite3_close(db)
                db = nil
                throw Failure(message: "can't open the library at \(url.lastPathComponent)")
            }
            try query("SELECT 1 FROM sqlite_master WHERE name = 'quality'", []) { _ in hasQuality = true }
            if let covers {
                try query("ATTACH ?1 AS art", [covers.absoluteString + "?immutable=1"]) { _ in }
                hasCovers = true
            }
        }

        deinit { sqlite3_close(db) }

        func query(_ sql: String, _ values: [Any], _ each: (OpaquePointer) -> Void) throws {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
            defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (index, value) in values.enumerated() {
                if let number = value as? Int {
                    sqlite3_bind_int64(statement, Int32(index + 1), Int64(number))
                } else {
                    sqlite3_bind_text(statement, Int32(index + 1), "\(value)", -1, transient)
                }
            }
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: each(statement)
                case SQLITE_DONE: return
                default: throw failure()
                }
            }
        }

        private func failure() -> Failure { Failure(message: String(cString: sqlite3_errmsg(db))) }
    }

    private var connection: Connection?
    /// Apart from the rest, since they come later and change more often.
    private var heard: Connection?
    private let lock = NSLock()

    /// An empty library, until there is one to open.
    public init() {}

    public init(url: URL, covers: URL? = nil) throws {
        try open(url, covers: covers)
    }

    /// Takes the place of whatever was open, which is kept if this one won't.
    public func open(_ url: URL, covers: URL? = nil) throws {
        let opened = try Connection(url: url, covers: covers)
        lock.withLock { connection = opened }
    }

    /// Leaves it as empty as it began.
    public func close() { lock.withLock { (connection, heard) = (nil, nil) } }

    public func open(waveforms url: URL) throws {
        let opened = try Connection(url: url, covers: nil)
        // Only to see that it's what it should be.
        try opened.query("SELECT key, seconds, shape FROM waveforms LIMIT 1", []) { _ in }
        lock.withLock { heard = opened }
    }

    private var hasCovers: Bool { lock.withLock { connection?.hasCovers ?? false } }
    private var hasQuality: Bool { lock.withLock { connection?.hasQuality ?? false } }

    /// Tracks known to sound worse than the least asked for are left out, and
    /// those not measured are kept. Given some keys, only those are looked through.
    public func search(_ text: String, atLeast kbps: Int = 0, only keys: Set<String>? = nil, limit: Int = 200) throws -> [Track] {
        let terms = Library.terms(text)
        if terms.isEmpty { return [] }
        return try tracks("""
            SELECT tracks.*, \(kbpsColumn) FROM search JOIN tracks ON tracks.id = search.rowid \(qualityJoin)
            WHERE search MATCH ?1 AND (\(kbpsColumn) IS NULL OR \(kbpsColumn) >= ?3) \(isOneOf(keys, 4)) ORDER BY rank LIMIT ?2
            """, [terms, limit, kbps] + json(keys))
    }

    /// The tracks with these keys, an album at a time.
    public func tracks(_ keys: Set<String>) throws -> [Track] {
        try tracks("SELECT tracks.*, \(kbpsColumn) FROM tracks \(qualityJoin) WHERE 1 \(isOneOf(keys, 1)) ORDER BY tracks.key", json(keys))
    }

    /// Too many keys for a parameter each, so they go as one list.
    private func isOneOf(_ keys: Set<String>?, _ parameter: Int) -> String {
        keys == nil ? "" : "AND tracks.key IN (SELECT value FROM json_each(?\(parameter)))"
    }

    private func json(_ keys: Set<String>?) throws -> [Any] {
        try keys.map { [String(decoding: try JSONEncoder().encode($0), as: UTF8.self)] } ?? []
    }

    /// Everything in the same directory, in running order.
    public func album(of track: Track) throws -> [Track] {
        let folder = track.folder
        if folder.isEmpty { return [track] }
        return try tracks("""
            SELECT tracks.*, \(kbpsColumn) FROM tracks \(qualityJoin)
            WHERE substr(tracks.key, 1, length(?1)) = ?1 ORDER BY tracks.key
            """, [folder + "/"])
    }

    /// Any tracks at all that can be played, other than those with the keys given.
    public func random(_ count: Int, atLeast kbps: Int = 0, except keys: Set<String> = [], only some: Set<String>? = nil) throws -> [Track] {
        // More than are needed, to make up for those that are then left out.
        let found = try tracks("""
            SELECT tracks.*, \(kbpsColumn) FROM tracks \(qualityJoin)
            WHERE (\(kbpsColumn) IS NULL OR \(kbpsColumn) >= ?1) \(isOneOf(some, 3)) ORDER BY random() LIMIT ?2
            """, [kbps, count * 2 + keys.count] + json(some))
        return Array(found.filter { $0.isPlayable && !keys.contains($0.key) }.prefix(count))
    }

    private var kbpsColumn: String { hasQuality ? "quality.kbps" : "NULL" }
    private var qualityJoin: String { hasQuality ? "LEFT JOIN quality ON quality.key = tracks.key" : "" }

    /// The track's marks, a hand-set one taking the place of a detected one.
    public func cues(for track: Track) throws -> Cues {
        var cues = Cues(length: track.length)
        try query("SELECT name, seconds FROM cues WHERE key = ?1 ORDER BY source = 'manual'", [track.key]) { row in
            let seconds = sqlite3_column_double(row, 1)
            switch Library.text(row, 0) {
            case "cue_in": cues.cueIn = seconds
            case "segue": cues.next = seconds
            case "cue_out": cues.cueOut = seconds
            case "gap": cues.gapStart = seconds
            case "resume": cues.resume = seconds
            default: break
            }
        }
        return cues
    }

    public func loudness(for track: Track) throws -> Loudness? {
        var found: Loudness?
        try query("SELECT lufs, peak FROM loudness WHERE key = ?1", [track.key]) { row in
            found = Loudness(lufs: sqlite3_column_double(row, 0), peak: sqlite3_column_double(row, 1))
        }
        return found
    }

    /// For a track that segue has listened to, from a segue that publishes them.
    public func waveform(for track: Track) throws -> Waveform? {
        var found: Waveform?
        try lock.withLock {
            try heard?.query("SELECT seconds, shape FROM waveforms WHERE key = ?1", [track.key]) { row in
                guard let bytes = sqlite3_column_blob(row, 1) else { return }
                found = Waveform(seconds: sqlite3_column_double(row, 0),
                                 shape: Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 1))))
            }
        }
        return found
    }

    /// The jpeg for a track's album, for the many that have one.
    public func cover(for track: Track) throws -> Data? {
        guard hasCovers else { return nil }
        var found: Data?
        try query("SELECT image FROM art.covers WHERE folder = ?1 AND album = ?2", [track.folder, track.album]) { row in
            guard let bytes = sqlite3_column_blob(row, 0) else { return }
            found = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
        }
        return found
    }

    /// A track from each album that has a cover, for those with something to play.
    public func albumsWithCovers(only keys: Set<String>? = nil) throws -> [Track] {
        guard hasCovers else { return [] }
        // What's left of a key without the letters of its file name is its folder.
        return try tracks("""
            SELECT tracks.*, \(kbpsColumn), min(tracks.key) FROM tracks \(qualityJoin)
            JOIN art.covers ON covers.folder = rtrim(rtrim(tracks.key, replace(tracks.key, '/', '')), '/')
              AND covers.album = ifnull(tracks.album, '')
            WHERE 1 \(isOneOf(keys, 1)) GROUP BY covers.folder, covers.album
            """, json(keys)).filter(\.isPlayable)
    }

    /// Words only, quoted so none is read as fts5 syntax, and every one a prefix.
    static func terms(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .split { !($0.isLetter || $0.isNumber) }
            .map { "\"\($0)\"*" }.joined(separator: " ")
    }

    private func tracks(_ sql: String, _ values: [Any]) throws -> [Track] {
        var found: [Track] = []
        try query(sql, values) { row in
            var columns: [String: Int32] = [:]
            for index in 0..<sqlite3_column_count(row) {
                columns[String(cString: sqlite3_column_name(row, index))] = index
            }
            func text(_ name: String) -> String { columns[name].map { Library.text(row, $0) } ?? "" }
            func int(_ name: String) -> Int64 { columns[name].map { sqlite3_column_int64(row, $0) } ?? 0 }
            let key = text("key")
            let title = text("title")
            found.append(Track(id: int("id"), key: key,
                               title: title.isEmpty ? (key as NSString).lastPathComponent : title,
                               artist: text("artist"), album: text("album"),
                               length: Double(int("length")), size: int("size"), mtime: int("mtime"),
                               kbps: columns["kbps"].flatMap {
                                   sqlite3_column_type(row, $0) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(row, $0))
                               }))
        }
        return found
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private func query(_ sql: String, _ values: [Any], _ each: (OpaquePointer) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try connection?.query(sql, values, each)
    }
}
