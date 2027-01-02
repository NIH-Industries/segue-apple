import Foundation
import Observation
import SegueKit

/// Where the music comes from, and everything that has been fetched from
/// there. Each has folders of its own, so one collection never gets into another.
@MainActor
@Observable
final class Place {
    private(set) var source: Source
    let downloads: Downloads
    /// What is open, which changes when a newer one arrives.
    private(set) var installed: LibraryStore.Installed?
    private(set) var isUpdating = false
    private(set) var updateProblem: String?
    private let cache: TrackCache
    private let store: LibraryStore
    private let remote: Remote

    init(_ source: Source, client: any SourceClient, reachability: Reachability) throws {
        let remote = Remote(client)
        let fetch: @Sendable (String) async throws -> URL = { key in
            if await reachability.isOffline { throw Reachability.Offline() }
            do {
                return try await remote.download(key)
            } catch let error as URLError {
                if error.code != .cancelled { await reachability.check() }
                throw error
            }
        }
        // Shared by them all, so there's only the one limit on its size.
        let cache = try TrackCache(directory: URL.cachesDirectory.appending(path: "tracks"), download: fetch)
        let folders = Place.folders(for: source)
        downloads = try Downloads(directory: folders.downloads) { track in
            if let copy = await cache.copy(of: track) { return copy }
            return try await fetch(track.key)
        }
        store = try LibraryStore(directory: folders.library, download: fetch)
        installed = LibraryStore.installed(in: folders.library)
        self.source = source
        self.cache = cache
        self.remote = remote
    }

    func file(for track: Track) async throws -> URL {
        if let file = downloads.file(for: track) { return file }
        return try await cache.file(for: track)
    }

    /// The same collection, by way of a different key.
    func use(_ source: Source, client: any SourceClient) async {
        await remote.use(client)
        self.source = source
    }

    /// Looks for a newer library, handing it over to be opened if there is one, and then for its waveforms.
    func update(open: (LibraryStore.Installed) throws -> Void, openWaveforms: (URL) throws -> Void) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            if let found = try await store.update() {
                try open(found)
                installed = found
            }
            await store.tidy()
            updateProblem = nil
        } catch {
            updateProblem = error.localizedDescription
            return
        }
        // Nothing is said if they can't be had, as everything works without them.
        guard let waveforms = try? await store.updateWaveforms() else { return }
        do {
            try openWaveforms(waveforms)
            await store.tidy()
        } catch {
            try? FileManager.default.removeItem(at: waveforms)
        }
    }

    /// One that won't open is as good as none, and is fetched again.
    func discardLibrary() {
        if let installed { try? FileManager.default.removeItem(at: installed.library) }
        installed = nil
    }

    static func removeFiles(of source: Source) {
        let folders = folders(for: source)
        for folder in [folders.library, folders.downloads] { try? FileManager.default.removeItem(at: folder) }
        if source.kind != .backblaze { try? FileManager.default.removeItem(at: folders.library.deletingLastPathComponent()) }
    }

    /// The room taken by what was downloaded from everywhere but here.
    nonisolated static func bytesElsewhere(than source: Source) -> Int64 {
        let sources = URL.applicationSupportDirectory.appending(path: "sources")
        let others = (try? FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)) ?? []
        let all = others.map { $0.appending(path: "downloads") } + [URL.applicationSupportDirectory.appending(path: "downloads")]
        let here = folders(for: source).downloads.standardizedFileURL.path
        return all.filter { $0.standardizedFileURL.path != here }.reduce(0) { $0 + Downloads.bytes(in: $1) }
    }

    private nonisolated static func folders(for source: Source) -> (library: URL, downloads: URL) {
        var root = URL.applicationSupportDirectory
        // Backblaze keeps the folders it had when there was nothing else.
        if source.kind != .backblaze { root.append(path: "sources/\(source.id)") }
        return (root.appending(path: "library"), root.appending(path: "downloads"))
    }
}
