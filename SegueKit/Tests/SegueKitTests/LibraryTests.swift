import Foundation
import SQLite3
import Testing
@testable import SegueKit

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "segue-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A library laid out as segue's is, with only the columns this reads.
func makeLibrary(_ sql: String = "", covers: String? = nil) throws -> Library {
    let directory = try temporaryDirectory()
    let url = directory.appending(path: "library.db")
    let schema = """
        CREATE TABLE tracks (id INTEGER PRIMARY KEY, key TEXT, title TEXT, artist TEXT, album TEXT,
          albumartist TEXT, length INTEGER, size INTEGER, mtime INTEGER);
        CREATE VIRTUAL TABLE search USING fts5(title, artist, album, albumartist,
          content = 'tracks', content_rowid = 'id', tokenize = 'unicode61');
        CREATE TABLE cues (key TEXT, name TEXT, source TEXT, seconds REAL);
        CREATE TABLE loudness (key TEXT, lufs REAL, peak REAL);
        \(sql)
        INSERT INTO search(search) VALUES ('rebuild');
        """
    try makeDatabase(at: url, schema)
    guard let covers else { return try Library(url: url) }
    let art = directory.appending(path: "covers.db")
    try makeDatabase(at: art, "CREATE TABLE covers (folder TEXT, album TEXT, stamp TEXT, image BLOB); \(covers)")
    return try Library(url: url, covers: art)
}

func makeDatabase(at url: URL, _ sql: String) throws {
    var db: OpaquePointer?
    sqlite3_open(url.path, &db)
    defer { sqlite3_close(db) }
    var message: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
        throw Library.Failure(message: message.map { String(cString: $0) } ?? "")
    }
}

@Suite struct LibraryTests {
    let library = try! makeLibrary("""
        INSERT INTO tracks VALUES
          (1, 'A/ABBA/Waterloo/02 Hasta mañana.mp3', 'Hasta mañana', 'ABBA', 'Waterloo', 'ABBA', 188, 10, 20),
          (2, 'A/ABBA/Waterloo/01 Waterloo.mp3', 'Waterloo', 'ABBA', 'Waterloo', 'ABBA', 166, 10, 20),
          (3, 'A/ABBA/Waterloo_/01 Other.wma', NULL, 'ABBA', 'Not it', 'ABBA', 100, 10, 20);
        INSERT INTO cues VALUES ('k', 'segue', 'manual', 90), ('k', 'segue', 'detected', 80),
          ('k', 'cue_in', 'detected', 1.5);
        INSERT INTO loudness VALUES ('k', -9.5, -0.1);
        """)

    @Test func picksAtRandomOnlyWhatCanBePlayedAndHasntBeen() throws {
        #expect(Set(try library.random(5).map(\.id)) == [1, 2])
        #expect(try library.random(1).count == 1)
        #expect(try library.random(5, except: ["A/ABBA/Waterloo/01 Waterloo.mp3"]).map(\.id) == [1])
        #expect(try Library().random(5).isEmpty)
    }

    @Test func keepsToTheKeysGiven() throws {
        let keys: Set = ["A/ABBA/Waterloo/02 Hasta mañana.mp3", "not/there.mp3"]
        #expect(try library.search("abba", only: keys).map(\.id) == [1])
        #expect(try library.search("abba", only: []).isEmpty)
        #expect(try library.random(5, only: keys).map(\.id) == [1])
        #expect(try library.tracks(keys).map(\.id) == [1])
    }

    @Test func leavesPoorTracksOutOfRandomPlay() throws {
        let library = try makeLibrary("""
            INSERT INTO tracks VALUES (1, 'a.mp3', 'a', '', '', '', 1, 1, 1), (2, 'b.mp3', 'b', '', '', '', 1, 1, 1),
              (3, 'c.mp3', 'c', '', '', '', 1, 1, 1);
            CREATE TABLE quality (key TEXT, kbps INTEGER);
            INSERT INTO quality VALUES ('a.mp3', 128), ('b.mp3', 320);
            """)
        #expect(Set(try library.random(5, atLeast: 192).map(\.id)) == [2, 3])
    }

    @Test func findsWordsByTheirStartWithOrWithoutAccents() throws {
        #expect(try library.search("abb mañ").map(\.id) == [1])
        #expect(try library.search("manana").map(\.id) == [1])
    }

    @Test(arguments: ["", "  ", "!?", "\"", "NOT", "abba AND (", "title:x*"])
    func takesAnythingTypedWithoutFailing(text: String) throws {
        _ = try library.search(text)
    }

    @Test func givesAnAlbumInRunningOrderAndNothingElse() throws {
        let track = try #require(try library.search("manana").first)
        #expect(try library.album(of: track).map(\.id) == [2, 1])
    }

    @Test func fallsBackToTheFileNameAndKnowsWhatCantBePlayed() throws {
        let track = try #require(try library.search("not it").first)
        #expect(track.title == "01 Other.wma")
        #expect(!track.isPlayable)
    }

    @Test func findsTheCoverForATracksOwnAlbum() throws {
        let covers = "INSERT INTO covers VALUES ('x', 'one', '', x'01'), ('x', 'two', '', x'02'), ('', '', '', x'03');"
        let library = try makeLibrary(covers: covers)
        #expect(try library.cover(for: Track(id: 1, key: "x/1.mp3", album: "two")) == Data([2]))
        #expect(try library.cover(for: Track(id: 1, key: "loose.mp3")) == Data([3]))
        #expect(try library.cover(for: Track(id: 1, key: "y/1.mp3", album: "two")) == nil)
        #expect(try makeLibrary().cover(for: Track(id: 1, key: "x/1.mp3", album: "two")) == nil)
    }

    @Test func givesATrackFromEachAlbumWithACover() throws {
        let library = try makeLibrary("""
            INSERT INTO tracks (id, key, album) VALUES (1, 'x y/é/2.mp3', 'one'), (2, 'x y/é/1.mp3', 'one'), (3, 'x y/é/3.mp3', 'two'),
              (4, 'x y/4.mp3', 'one'), (5, 'loose.mp3', NULL), (6, 'w/6.wma', 'wma');
            """, covers: """
            INSERT INTO covers VALUES ('x y/é', 'one', '', x'01'), ('x y/é', 'two', '', x'02'), ('', '', '', x'03'),
              ('w', 'wma', '', x'04'), ('gone', 'gone', '', x'05');
            """)
        let found = try library.albumsWithCovers()
        #expect(Set(found.map(\.id)) == [2, 3, 5])
        #expect(try found.allSatisfy { try library.cover(for: $0) != nil })
        #expect(try library.albumsWithCovers(only: ["x y/é/3.mp3", "x y/4.mp3"]).map(\.id) == [3])
        #expect(try self.library.albumsWithCovers().isEmpty)
    }

    @Test func leavesOutWhatIsKnownToSoundPoor() throws {
        let library = try makeLibrary("""
            INSERT INTO tracks (id, key, title, artist) VALUES (1, 'x/1.mp3', 'one', 'a'), (2, 'x/2.mp3', 'two', 'a'),
              (3, 'x/3.mp3', 'three', 'a');
            CREATE TABLE quality (key TEXT PRIMARY KEY, kbps INTEGER);
            INSERT INTO quality VALUES ('x/1.mp3', 128), ('x/2.mp3', 1411);
            """)
        #expect(Set(try library.search("a").map(\.id)) == [1, 2, 3])
        #expect(Set(try library.search("a", atLeast: 192).map(\.id)) == [2, 3])
        let album = try library.album(of: Track(id: 1, key: "x/1.mp3"))
        #expect(album.map(\.quality) == ["128k", "lossless", nil])
        #expect(try self.library.search("abba", atLeast: 192).count == 3)
    }

    @Test func prefersMarksSetByHand() throws {
        let track = Track(id: 1, key: "k", length: 100)
        #expect(try library.cues(for: track) == Cues(length: 100, cueIn: 1.5, next: 90))
        #expect(try library.loudness(for: track) == Loudness(lufs: -9.5, peak: -0.1))
        #expect(try library.loudness(for: Track(id: 2, key: "none")) == nil)
    }
}
