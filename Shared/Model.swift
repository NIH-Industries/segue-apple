import Foundation
import Observation
import SegueKit

@MainActor
@Observable
final class Model {
    /// One for the screens and Siri alike, whichever comes first.
    static let shared = Result { try Model() }

    let library = Library()
    let player: Player
    let covers: Covers
    let scrobbler: Scrobbler
    let downloads: Downloads
    let reachability: Reachability
    private(set) var credentials: B2Credentials?
    /// What is open, which changes when a newer one arrives.
    private(set) var installed: LibraryStore.Installed?
    private(set) var isUpdating = false
    private(set) var updateProblem: String?
    private let store: LibraryStore
    private let client: B2Client
    private let remote: RemoteControls

    init() throws {
        var api = B2Client.api
        var credentials: B2Credentials? = Keychain.load(.b2)
        var muted = false
        #if DEBUG
        // bin/fake-b2 stands in for Backblaze in the simulator.
        let environment = ProcessInfo.processInfo.environment
        if let fake = environment["SEGUE_B2_API"].flatMap(URL.init) {
            api = fake
            credentials = B2Credentials(keyID: "fake", applicationKey: "fake")
        }
        muted = environment["SEGUE_MUTE"] != nil
        #endif
        let client = B2Client(credentials: credentials, api: api)
        var probe: @Sendable () async -> Bool = { [api] in await Reachability.answers(api) }
        #if DEBUG
        if environment["SEGUE_OFFLINE"] != nil { probe = { false } }
        #endif
        let reachability = Reachability(probe: probe)
        let fetch: @Sendable (String) async throws -> URL = { key in
            if await reachability.isOffline { throw Reachability.Offline() }
            do {
                return try await client.download(key)
            } catch let error as URLError {
                if error.code != .cancelled { await reachability.check() }
                throw error
            }
        }
        let cache = try TrackCache(directory: URL.cachesDirectory.appending(path: "tracks"), download: fetch)
        let downloads = try Downloads(directory: URL.applicationSupportDirectory.appending(path: "downloads")) { track in
            if let copy = await cache.copy(of: track) { return copy }
            return try await fetch(track.key)
        }
        self.reachability = reachability
        self.downloads = downloads
        self.client = client
        self.credentials = credentials
        let directory = URL.applicationSupportDirectory.appending(path: "library")
        store = try LibraryStore(directory: directory, download: fetch)
        if let found = LibraryStore.installed(in: directory) {
            do {
                try library.open(found.library, covers: found.covers)
                installed = found
            } catch {
                // One that won't open is as good as none, and is fetched again.
                try? FileManager.default.removeItem(at: found.library)
            }
        }
        covers = Covers(library: library)
        player = Player(library: library, muted: muted) { track in
            if let file = await downloads.file(for: track) { return file }
            return try await cache.file(for: track)
        }
        player.pick = { [library, downloads, reachability] count, keys in
            let least = UserDefaults.standard.integer(forKey: "leastQuality")
            return (try? library.random(count, atLeast: least, except: keys,
                                       only: reachability.isOffline ? downloads.keys : nil)) ?? []
        }
        scrobbler = Scrobbler(player: player)
        remote = RemoteControls(player: player, covers: covers)
        reachability.onChange = { [weak self] offline in
            guard let self else { return }
            self.player.isOffline = offline
            self.downloads.isOffline = offline
            if !offline {
                self.scrobbler.send()
                Task { await self.update() }
            }
        }
        reachability.start()
        downloads.resume()
        #if DEBUG
        if let words = environment["SEGUE_QUEUE"] {
            Task {
                while installed == nil { try? await Task.sleep(for: .seconds(0.2)) }
                player.add(Array(((try? library.search(words)) ?? []).prefix(5)))
            }
        }
        if environment["SEGUE_RANDOM"] != nil {
            Task {
                while installed == nil { try? await Task.sleep(for: .seconds(0.2)) }
                player.playRandom(true)
            }
        }
        // Only the end of each track, for listening to one transition after another.
        if environment["SEGUE_ENDINGS"] != nil {
            Task { [player] in
                var last: UUID?
                while true {
                    try? await Task.sleep(for: .seconds(1))
                    guard let current = player.current, current.id != last, player.position > 6 else { continue }
                    last = current.id
                    player.seek(to: player.duration - 12)
                }
            }
        }
        #endif
    }

    // MARK: Finding things, which with no signal is only among the downloads

    /// Changes whenever the same search might find something else.
    var searchable: String {
        "\(installed?.library.lastPathComponent ?? "") \(reachability.isOffline ? "\(downloads.count)" : "online")"
    }

    /// Everything that's downloaded, when offline and not looking for anything in particular.
    func search(_ words: String, atLeast least: Int) async throws -> [Track] {
        let library = library
        guard reachability.isOffline else {
            return try await Task.detached { try library.search(words, atLeast: least) }.value
        }
        // However they sound, since they were asked for.
        let keys = downloads.keys
        return try await Task.detached {
            words.isEmpty ? try library.tracks(keys) : try library.search(words, only: keys)
        }.value
    }

    /// As much of it as can be played.
    func album(of track: Track) throws -> [Track] {
        let album = try library.album(of: track)
        guard reachability.isOffline else { return album }
        let keys = downloads.keys
        return album.filter { keys.contains($0.key) }
    }

    func wholeAlbum(of track: Track) -> [Track] { (try? library.album(of: track)) ?? [track] }

    /// Looks for a newer library, and has it take the place of this one. What's
    /// playing carries on, since a track is only looked up as it starts.
    func update() async {
        guard credentials != nil, !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            if let found = try await store.update() {
                try library.open(found.library, covers: found.covers)
                covers.forget()
                installed = found
                downloads.refresh(from: try library.tracks(downloads.keys.union(downloads.waiting.map(\.key))))
            }
            await store.tidy()
            updateProblem = nil
        } catch {
            updateProblem = error.localizedDescription
        }
    }

    /// Only kept once Backblaze has accepted it. Gives back the bucket's name.
    func use(_ new: B2Credentials) async throws -> String {
        await client.use(new)
        do {
            let bucket = try await client.connect()
            try Keychain.save(new, as: .b2)
            credentials = new
            player.retry()
            downloads.resume()
            Task { await update() }
            return bucket
        } catch {
            await client.use(credentials)
            throw error
        }
    }
}
