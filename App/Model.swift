import Foundation
import Observation
import SegueKit

@MainActor
@Observable
final class Model {
    let library: Library
    let player: Player
    let covers: Covers
    private(set) var credentials: B2Credentials?
    private let client: B2Client
    private let remote: RemoteControls

    init() throws {
        guard let url = Bundle.main.url(forResource: "library", withExtension: "db") else {
            throw CocoaError(.fileNoSuchFile)
        }
        var api = B2Client.api
        var credentials = Keychain.load()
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
        library = try Library(url: url, covers: Bundle.main.url(forResource: "covers", withExtension: "db"))
        covers = Covers(library: library)
        player = Player(library: library, muted: muted) { try await cache.file(for: $0) }
        remote = RemoteControls(player: player, covers: covers)
        #if DEBUG
        if let words = environment["SEGUE_QUEUE"] {
            player.add(Array(try library.search(words).prefix(5)))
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

    /// Only kept once Backblaze has accepted it. Gives back the bucket's name.
    func use(_ new: B2Credentials) async throws -> String {
        await client.use(new)
        do {
            let bucket = try await client.connect()
            try Keychain.save(new)
            credentials = new
            player.retry()
            return bucket
        } catch {
            await client.use(credentials)
            throw error
        }
    }
}
