import CryptoKit
import Foundation
import Testing
@testable import SegueKit

@Suite struct LibraryStoreTests {
    /// A bucket in a directory, that counts what is asked of it.
    actor Bucket {
        let directory: URL
        var requests: [String] = []

        init() throws {
            directory = try temporaryDirectory()
            try FileManager.default.createDirectory(at: directory.appending(path: ".segue"), withIntermediateDirectories: true)
        }

        func download(_ key: String) throws -> URL {
            requests.append((key as NSString).lastPathComponent)
            let file = directory.appending(path: key)
            guard FileManager.default.fileExists(atPath: file.path) else { throw SourceError.notFound(key) }
            let copy = try temporaryDirectory().appending(path: "download")
            try FileManager.default.copyItem(at: file, to: copy)
            return copy
        }

        func forget() { requests = [] }

        /// What segue publish does.
        func publish(title: String, covers: Bool = true, version: Int = 1, damaged: Bool = false, waveform: String? = nil) throws {
            var files = ["library": try add("library", compressed: true, damaged: damaged, """
                CREATE TABLE tracks (id INTEGER PRIMARY KEY, key TEXT, title TEXT, artist TEXT, album TEXT);
                CREATE VIRTUAL TABLE search USING fts5(title, content = 'tracks', content_rowid = 'id');
                INSERT INTO tracks VALUES (1, 'x/1.mp3', '\(title)', 'a', 'one');
                INSERT INTO search(search) VALUES ('rebuild');
                """)]
            if covers {
                files["covers"] = try add("covers", compressed: false, damaged: false, """
                    CREATE TABLE covers (folder TEXT, album TEXT, image BLOB);
                    INSERT INTO covers VALUES ('x', 'one', x'01');
                    """)
            }
            if let waveform {
                files["waveforms"] = try add("waveforms", compressed: true, damaged: false, """
                    CREATE TABLE waveforms (key TEXT PRIMARY KEY, seconds REAL, shape BLOB) WITHOUT ROWID;
                    INSERT INTO waveforms VALUES ('x/1.mp3', 9, x'\(waveform)');
                    """)
            }
            let manifest: [String: Any] = ["version": version, "published": "2026-12-26T04:00:00Z", "tracks": 1, "files": files]
            try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appending(path: ".segue/manifest.json"))
        }

        private func add(_ kind: String, compressed: Bool, damaged: Bool, _ sql: String) throws -> [String: Any] {
            let database = try temporaryDirectory().appending(path: "it.db")
            try makeDatabase(at: database, sql)
            let data = try Data(contentsOf: database)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let name = "\(kind)-\(digest.prefix(16)).\(compressed ? "deflate" : "db")"
            var stored = compressed ? try (data as NSData).compressed(using: .zlib) as Data : data
            if damaged { stored = stored.prefix(stored.count / 2) }
            try stored.write(to: directory.appending(path: ".segue/\(name)"))
            return ["name": name, "sha256": digest, "bytes": stored.count, "compressed": compressed]
        }
    }

    let bucket: Bucket
    let directory: URL
    let store: LibraryStore

    init() throws {
        let bucket = try Bucket()
        self.bucket = bucket
        directory = try temporaryDirectory()
        store = try LibraryStore(directory: directory) { try await bucket.download($0) }
    }

    @Test func fetchesALibraryThenOnlyWhatChanges() async throws {
        #expect(LibraryStore.installed(in: directory) == nil)
        try await bucket.publish(title: "first")
        let first = try #require(try await store.update())
        #expect(first == LibraryStore.installed(in: directory))
        let library = Library()
        #expect(try library.search("first").isEmpty)
        try library.open(first.library, covers: first.covers)
        let track = try #require(try library.search("first").first)
        #expect(try library.cover(for: track) == Data([1]))

        await bucket.forget()
        #expect(try await store.update() == nil)
        #expect(await bucket.requests == ["manifest.json"])

        await bucket.forget()
        try await bucket.publish(title: "second")
        let second = try #require(try await store.update())
        #expect(await bucket.requests.count == 2) // the covers are the same
        try library.open(second.library, covers: second.covers)
        await store.tidy()
        #expect(try library.search("second").count == 1)
        #expect(try library.search("first").isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 3)
    }

    @Test func keepsWhatItHasWhenTheNewOneIsNoGood() async throws {
        try await bucket.publish(title: "first", covers: false)
        let first = try await store.update()
        try await bucket.publish(title: "second", damaged: true)
        await #expect(throws: LibraryStore.Failure.self) { try await store.update() }
        #expect(LibraryStore.installed(in: directory) == first)
        try await bucket.publish(title: "third", version: 2)
        await #expect(throws: LibraryStore.Failure.tooNew) { try await store.update() }
        #expect(LibraryStore.installed(in: directory) == first)
    }

    @Test func fetchesWaveformsAfterTheRestAndKeepsTheOldOnesMeanwhile() async throws {
        try await bucket.publish(title: "first", waveform: "01")
        let first = try #require(try await store.update())
        #expect(first.waveforms == nil)
        #expect(await bucket.requests.count == 3)
        let old = try #require(try await store.updateWaveforms())
        await store.tidy()
        #expect(LibraryStore.installed(in: directory)?.waveforms == old)
        #expect(try await store.updateWaveforms() == nil)

        // Only they have changed, so there's no library to open again.
        await bucket.forget()
        try await bucket.publish(title: "first", waveform: "02")
        #expect(try await store.update() == nil)
        await store.tidy()
        #expect(LibraryStore.installed(in: directory)?.waveforms == old)
        let new = try #require(try await store.updateWaveforms())
        #expect(new != old)
        await store.tidy()
        #expect(LibraryStore.installed(in: directory)?.waveforms == new)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(await bucket.requests.count == 2)
    }

    @Test func saysWhenNothingHasBeenPublished() async {
        await #expect(throws: LibraryStore.Failure.notPublished) { try await store.update() }
    }
}
