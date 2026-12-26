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
func makeLibrary(_ sql: String = "") throws -> Library {
    let url = try temporaryDirectory().appending(path: "library.db")
    var db: OpaquePointer?
    sqlite3_open(url.path, &db)
    defer { sqlite3_close(db) }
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
    var message: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, schema, nil, nil, &message) == SQLITE_OK else {
        throw Library.Failure(message: message.map { String(cString: $0) } ?? "")
    }
    return try Library(url: url)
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

    @Test func prefersMarksSetByHand() throws {
        let track = Track(id: 1, key: "k", length: 100)
        #expect(try library.cues(for: track) == Cues(length: 100, cueIn: 1.5, next: 90))
        #expect(try library.loudness(for: track) == Loudness(lufs: -9.5, peak: -0.1))
        #expect(try library.loudness(for: Track(id: 2, key: "none")) == nil)
    }
}
