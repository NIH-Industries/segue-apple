import CryptoKit
import Foundation

/// The library, covers and waveforms that segue publish put beside the music, kept on the
/// phone and replaced when there are newer ones.
public actor LibraryStore {
    public struct Manifest: Codable, Equatable, Sendable {
        public struct File: Codable, Equatable, Sendable {
            var name: String
            var sha256: String
            var bytes: Int64
            var compressed: Bool
        }
        struct Files: Codable, Equatable, Sendable {
            var library: File
            var covers: File?
            var waveforms: File?
        }
        var version: Int
        public var published: Date
        public var tracks: Int
        var files: Files
    }

    /// What is on the phone, ready to be opened.
    public struct Installed: Equatable, Sendable {
        public let manifest: Manifest
        public let library: URL
        public let covers: URL?
        /// Those from before, until the newest have arrived.
        public let waveforms: URL?
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case notPublished
        case tooNew
        case damaged(String)

        public var errorDescription: String? {
            switch self {
            case .notPublished: "There's no library there yet - run segue publish"
            case .tooNew: "The library was published by a newer segue - update the app"
            case .damaged(let name): "\(name) didn't arrive in one piece"
            }
        }
    }

    static let remote = ".segue"
    private static let manifestName = "manifest.json"
    static let manifestKey = "\(remote)/\(manifestName)"

    private let directory: URL
    private let download: @Sendable (String) async throws -> URL

    public init(directory: URL, download: @escaping @Sendable (String) async throws -> URL) throws {
        self.directory = directory
        self.download = download
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // It can all be fetched again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = directory
        try excluded.setResourceValues(values)
    }

    /// Whether there's a library to be had, for those with no other way to tell if they're any use.
    static func check(_ client: any SourceClient) async throws {
        do {
            let file = try await client.download(manifestKey)
            try? FileManager.default.removeItem(at: file)
        } catch SourceError.notFound {
            throw Failure.notPublished
        }
    }

    public nonisolated static func installed(in directory: URL) -> Installed? {
        guard let data = try? Data(contentsOf: directory.appending(path: manifestName)),
              let manifest = try? decode(data) else { return nil }
        let library = directory.appending(path: local(manifest.files.library))
        let covers = manifest.files.covers.map { directory.appending(path: local($0)) }
        guard ([library] + (covers.map { [$0] } ?? [])).allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return Installed(manifest: manifest, library: library, covers: covers, waveforms: waveforms(for: manifest, in: directory))
    }

    private static func waveforms(for manifest: Manifest, in directory: URL) -> URL? {
        guard let file = manifest.files.waveforms else { return nil }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let newest = local(file)
        let name = names.contains(newest) ? newest : names.first { $0.hasPrefix("waveforms-") && $0.hasSuffix(".db") }
        return name.map { directory.appending(path: $0) }
    }

    /// Fetches whatever has changed of the library and covers. Gives back what to
    /// open, or nil when neither is newer. What was there before is left until
    /// `tidy`, since it is still open.
    public func update() async throws -> Installed? {
        let manifest = try await fetchManifest()
        let before = LibraryStore.installed(in: directory)?.manifest.files
        if manifest.files == before { return nil }
        if let before, before.library == manifest.files.library, before.covers == manifest.files.covers {
            try save(manifest)
            return nil
        }

        for file in [manifest.files.library, manifest.files.covers].compactMap({ $0 }) { try await fetch(file) }
        let library = directory.appending(path: LibraryStore.local(manifest.files.library))
        let covers = manifest.files.covers.map { directory.appending(path: LibraryStore.local($0)) }
        // Opened before it takes the place of one that works.
        do {
            _ = try Library(url: library, covers: covers).search("a", limit: 1)
        } catch {
            for url in [library, covers].compactMap({ $0 }) { try? FileManager.default.removeItem(at: url) }
            throw Failure.damaged("The library")
        }
        try save(manifest)
        return LibraryStore.installed(in: directory)
    }

    /// Fetches the waveforms that go with what is installed, which can do without
    /// them meanwhile. Gives back what to open, or nil when there are no newer ones.
    public func updateWaveforms() async throws -> URL? {
        guard let file = LibraryStore.installed(in: directory)?.manifest.files.waveforms else { return nil }
        let url = directory.appending(path: LibraryStore.local(file))
        if FileManager.default.fileExists(atPath: url.path) { return nil }
        try await fetch(file)
        return url
    }

    private func save(_ manifest: Manifest) throws {
        try LibraryStore.encode(manifest).write(to: directory.appending(path: LibraryStore.manifestName), options: .atomic)
    }

    /// Removes everything but what is installed.
    public func tidy() {
        guard let installed = LibraryStore.installed(in: directory) else { return }
        let keep = Set([installed.library, installed.covers, installed.waveforms].compactMap { $0?.lastPathComponent } + [LibraryStore.manifestName])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where !keep.contains(name) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    private func fetchManifest() async throws -> Manifest {
        let file: URL
        do {
            file = try await download(LibraryStore.manifestKey)
        } catch SourceError.notFound {
            throw Failure.notPublished
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        struct Version: Decodable { let version: Int }
        if let found = try? JSONDecoder().decode(Version.self, from: data), found.version > 1 { throw Failure.tooNew }
        guard let manifest = try? LibraryStore.decode(data) else { throw Failure.damaged(LibraryStore.manifestName) }
        // The names become paths, so they had better only be names.
        let files = [manifest.files.library, manifest.files.covers, manifest.files.waveforms].compactMap { $0 }
        guard files.allSatisfy({ !$0.name.contains("/") && !$0.name.hasPrefix(".") }) else {
            throw Failure.damaged(LibraryStore.manifestName)
        }
        return manifest
    }

    private func fetch(_ file: Manifest.File) async throws {
        let destination = directory.appending(path: LibraryStore.local(file))
        if FileManager.default.fileExists(atPath: destination.path) { return }

        let temporary = try await download("\(LibraryStore.remote)/\(file.name)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        var data = try Data(contentsOf: temporary, options: .mappedIfSafe)
        if file.compressed {
            // Named for zlib, but it is the bare deflate stream that this reads.
            guard let whole = try? (data as NSData).decompressed(using: .zlib) as Data else { throw Failure.damaged(file.name) }
            data = whole
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == file.sha256 else { throw Failure.damaged(file.name) }
        try data.write(to: destination, options: .atomic)
    }

    private static func local(_ file: Manifest.File) -> String {
        (file.name as NSString).deletingPathExtension + ".db"
    }

    private static func decode(_ data: Data) throws -> Manifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Manifest.self, from: data)
    }

    private static func encode(_ manifest: Manifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(manifest)
    }
}
