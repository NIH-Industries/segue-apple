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
    let reachability: Reachability
    private let here: Here
    private let remote: RemoteControls

    /// For the player to ask, which is made before there's a model to ask instead.
    @MainActor
    @Observable
    fileprivate final class Here {
        var place: Place
        init(_ place: Place) { self.place = place }
    }

    /// From a link, and not used until that's been agreed to.
    var offered: Source?

    var source: Source { here.place.source }
    var downloads: Downloads { here.place.downloads }
    var installed: LibraryStore.Installed? { here.place.installed }
    var isUpdating: Bool { here.place.isUpdating }
    var updateProblem: String? { here.place.updateProblem }

    init() throws {
        var source = SavedSources.current
        var client = source.client()
        var server = source.server
        var muted = false
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        // bin/fake-b2 stands in for Backblaze in the simulator.
        if let fake = environment["SEGUE_B2_API"].flatMap(URL.init) {
            let credentials = B2Credentials(keyID: "fake", applicationKey: "fake")
            (source, client, server) = (.backblaze(credentials), B2Client(credentials: credentials, api: fake), fake)
        } else if let address = environment["SEGUE_WEB"].flatMap({ WebAddress($0) }) {
            source = .web(address)
            (client, server) = (source.client(), source.server)
        }
        muted = environment["SEGUE_MUTE"] != nil
        #endif
        var probe: @Sendable () async -> Bool = { [server] in await Reachability.answers(server) }
        #if DEBUG
        if environment["SEGUE_OFFLINE"] != nil { probe = { false } }
        #endif
        let reachability = Reachability(probe: probe)
        let here = Here(try Place(source, client: client, reachability: reachability))
        self.reachability = reachability
        self.here = here
        Model.openLibrary(of: here.place, in: library)
        covers = Covers(library: library)
        player = Player(library: library, muted: muted) { track in
            try await here.place.file(for: track)
        }
        player.pick = { [library, reachability] count, keys in
            let least = UserDefaults.standard.integer(forKey: "leastQuality")
            return (try? library.random(count, atLeast: least, except: keys,
                                       only: reachability.isOffline ? here.place.downloads.keys : nil)) ?? []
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

    /// The tracks that share its cover. Others may share its folder.
    func albumWithCover(of track: Track) throws -> [Track] {
        let album = try album(of: track).filter { $0.album == track.album }
        return album.isEmpty ? [track] : album
    }

    /// A track from each album there's a cover to show for.
    func albumsWithCovers() async -> [Track] {
        let library = library
        let keys = reachability.isOffline ? downloads.keys : nil
        return await Task.detached { (try? library.albumsWithCovers(only: keys)) ?? [] }.value
    }

    func wholeAlbum(of track: Track) -> [Track] { (try? library.album(of: track)) ?? [track] }

    /// Looks for a newer library, and has it take the place of this one. What's
    /// playing carries on, since a track is only looked up as it starts.
    func update() async {
        let place = here.place
        await place.update(open: { found in
            // Changed to another meanwhile, so it's only for next time.
            guard place === here.place else { return }
            try library.open(found.library, covers: found.covers)
            covers.forget()
            place.downloads.refresh(from: try library.tracks(place.downloads.keys.union(place.downloads.waiting.map(\.key))))
        }, openWaveforms: { url in
            guard place === here.place else { return }
            try library.open(waveforms: url)
            player.refreshWaveform()
        })
    }

    private static func openLibrary(of place: Place, in library: Library) {
        library.close()
        guard let found = place.installed else { return }
        do { try library.open(found.library, covers: found.covers) } catch { place.discardLibrary() }
        if let waveforms = found.waveforms { try? library.open(waveforms: waveforms) }
    }

    // MARK: Where the music comes from

    /// Throws if it can't be used. Gives back whether anyone else could use it too.
    func check(_ new: Source) async throws -> Bool {
        try await new.client().connect()
        return await new.isOpenToAnyone()
    }

    /// Only for one that has been checked.
    func use(_ new: Source) async throws {
        let client = new.client()
        let old = SavedSources.load(new.kind)
        try SavedSources.save(new)
        if new.id == source.id {
            await here.place.use(new, client: client)
            SavedSources.choose(new.kind)
            player.retry()
            downloads.resume()
            Task { await update() }
        } else {
            try change(to: new, client: client)
        }
        // Nothing leads back to it any more.
        if let old, old.id != new.id { Place.removeFiles(of: old) }
    }

    /// Stops what is playing, as it and the queue belong to the old one.
    func change(to new: Source) throws { try change(to: new, client: new.client()) }

    private func change(to new: Source, client: any SourceClient) throws {
        let place = try Place(new, client: client, reachability: reachability)
        player.clear()
        downloads.stop()
        SavedSources.choose(new.kind)
        here.place = place
        Model.openLibrary(of: place, in: library)
        covers.forget()
        downloads.isOffline = reachability.isOffline
        downloads.resume()
        let server = new.server
        reachability.use { await Reachability.answers(server) }
        Task { await update() }
    }

    /// Its key and everything fetched from it. If it's in use, the demo takes over.
    func forget(_ kind: Source.Kind) throws {
        guard kind != .demo else { return }
        let old = source.kind == kind ? source : SavedSources.load(kind)
        if source.kind == kind { try change(to: .demo) }
        SavedSources.remove(kind)
        if let old { Place.removeFiles(of: old) }
    }
}
