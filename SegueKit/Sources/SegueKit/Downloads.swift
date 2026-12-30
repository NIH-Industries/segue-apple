import Foundation
import Observation

/// Tracks asked for by name to be played with no signal. Unlike the cache,
/// they're kept until they are removed.
@MainActor
@Observable
public final class Downloads {
    private struct Index: Codable {
        var saved: [Track] = []
        var waiting: [Track] = []
    }

    public enum State { case none, waiting, saved }

    /// By key, since a track may be given another id by a newer library.
    private var saved: [String: Track] = [:]
    /// Still to be fetched, in the order they were asked for.
    public private(set) var waiting: [Track] = []
    public private(set) var problem: String?
    /// Nothing is fetched until there's a signal again.
    @ObservationIgnored public var isOffline = false {
        didSet {
            guard isOffline != oldValue else { return }
            fetching?.cancel()
            fetching = nil
            problem = nil
            fill()
        }
    }

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let fetch: @Sendable (Track) async throws -> URL
    @ObservationIgnored private var fetching: Task<Void, Never>?

    /// Takes the file that `fetch` gives it, rather than a copy.
    public init(directory: URL, fetch: @escaping @Sendable (Track) async throws -> URL) throws {
        self.directory = directory
        self.fetch = fetch
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // It can all be fetched again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = directory
        try excluded.setResourceValues(values)

        guard let data = try? Data(contentsOf: index), let found = try? JSONDecoder().decode(Index.self, from: data) else { return }
        for track in found.saved where FileManager.default.fileExists(atPath: place(for: track).path) { saved[track.key] = track }
        waiting = found.waiting
    }

    public var count: Int { saved.count }
    public var bytes: Int64 { saved.values.reduce(0) { $0 + $1.size } }
    public var keys: Set<String> { Set(saved.keys) }

    /// The room taken by those kept in a directory that needn't be open.
    public nonisolated static func bytes(in directory: URL) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.lastPathComponent != indexName }
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    public func state(of track: Track) -> State {
        if saved[track.key] != nil { return .saved }
        return waiting.contains { $0.key == track.key } ? .waiting : .none
    }

    /// Even one that has been retagged since, as that beats having nothing to play.
    public func file(for track: Track) -> URL? {
        guard let held = saved[track.key] else { return nil }
        let file = place(for: held)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    public func add(_ tracks: [Track]) {
        let known = Set(waiting.map(\.key)).union(saved.keys)
        waiting += tracks.filter { $0.isPlayable && !known.contains($0.key) }
        save()
        resume()
    }

    /// Those still waiting are no longer wanted either.
    public func remove(_ tracks: [Track]) {
        let keys = Set(tracks.map(\.key))
        waiting.removeAll { keys.contains($0.key) }
        for key in keys {
            guard let track = saved.removeValue(forKey: key) else { continue }
            try? FileManager.default.removeItem(at: place(for: track))
        }
        if waiting.isEmpty { problem = nil }
        save()
    }

    public func removeAll() { remove(Array(saved.values) + waiting) }

    /// Fetches again whatever has changed, given the tracks as a newer library
    /// has them. The old ones can be played until then.
    public func refresh(from tracks: [Track]) {
        let changed = tracks.filter { track in
            saved[track.key].map { TrackCache.name(for: $0) != TrackCache.name(for: track) } ?? false
        }
        let keys = Set(tracks.map(\.key))
        let current = Dictionary(tracks.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        waiting = waiting.map { keys.contains($0.key) ? current[$0.key]! : $0 }
        let known = Set(waiting.map(\.key))
        waiting += changed.filter { !known.contains($0.key) }
        save()
        fill()
    }

    /// Carries on with what is waiting, or has another go at what was refused.
    public func resume() {
        problem = nil
        fill()
    }

    /// For good, as another is to take its place. What was waiting still will be the next time it's opened.
    public func stop() {
        fetching?.cancel()
        waiting = []
    }

    /// One at a time, to leave some of the signal for what is playing.
    private func fill() {
        guard !isOffline, fetching == nil, !waiting.isEmpty else { return }
        fetching = Task { [weak self] in
            var wait = 2.0
            while !Task.isCancelled, let self, let track = self.waiting.first {
                do {
                    let file = try await self.fetch(track)
                    try self.keep(file, for: track)
                    if Task.isCancelled { return }
                    self.problem = nil
                    wait = 2
                } catch {
                    if Task.isCancelled { return }
                    if case SourceError.notFound = error {
                        self.waiting.removeAll { $0.key == track.key }
                        self.save()
                        self.problem = "\(track.title) isn't in the collection"
                        continue
                    }
                    self.problem = error.localizedDescription
                    if let error = error as? SourceError, error.needsAttention { break }
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(wait * 2, 60)
                }
            }
            if !Task.isCancelled { self?.fetching = nil }
        }
    }

    private func keep(_ file: URL, for track: Track) throws {
        defer { try? FileManager.default.removeItem(at: file) }
        // It may have been removed, or changed, while it was on its way.
        guard waiting.contains(track) else { return }
        let place = place(for: track)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: file, to: place)
        if let old = saved[track.key], self.place(for: old) != place { try? FileManager.default.removeItem(at: self.place(for: old)) }
        saved[track.key] = track
        waiting.removeAll { $0.key == track.key }
        save()
    }

    private nonisolated static let indexName = "index.json"
    private var index: URL { directory.appending(path: Downloads.indexName) }

    private func place(for track: Track) -> URL { directory.appending(path: TrackCache.name(for: track)) }

    private func save() {
        do {
            try JSONEncoder().encode(Index(saved: Array(saved.values), waiting: waiting)).write(to: index, options: .atomic)
        } catch {
            problem = error.localizedDescription
        }
    }
}
