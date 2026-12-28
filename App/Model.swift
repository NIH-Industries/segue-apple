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
        let cache = try TrackCache(directory: URL.cachesDirectory.appending(path: "tracks")) {
            try await client.download($0)
        }
        self.client = client
        self.credentials = credentials
        let directory = URL.applicationSupportDirectory.appending(path: "library")
        store = try LibraryStore(directory: directory) { try await client.download($0) }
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
        player = Player(library: library, muted: muted) { try await cache.file(for: $0) }
        player.pick = { [library] count, keys in
            let least = UserDefaults.standard.integer(forKey: "leastQuality")
            return (try? library.random(count, atLeast: least, except: keys)) ?? []
        }
        scrobbler = Scrobbler(player: player)
        remote = RemoteControls(player: player, covers: covers)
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
            Task { await update() }
            return bucket
        } catch {
            await client.use(credentials)
            throw error
        }
    }
}
