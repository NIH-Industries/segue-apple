import Foundation

/// Scrobbles waiting to be sent, kept on disk so that those made with no
/// signal, or just before the app was closed, still get there.
public actor ScrobbleQueue {
    public enum Outcome: Equatable, Sendable {
        case sent
        /// They are kept, for another go later.
        case waiting
        case needsSignIn
    }

    static let batch = 50

    private let file: URL
    private var scrobbles: [Scrobble]
    private var isSending = false

    public init(file: URL) {
        self.file = file
        scrobbles = (try? JSONDecoder().decode([Scrobble].self, from: Data(contentsOf: file))) ?? []
    }

    public var count: Int { scrobbles.count }

    public func add(_ scrobble: Scrobble) {
        scrobbles.append(scrobble)
        save()
    }

    public func send(with lastFM: LastFM, session: LastFM.Session) async -> Outcome {
        // Sending the same ones twice at once would be a waste.
        if isSending { return .waiting }
        isSending = true
        defer { isSending = false }

        while !scrobbles.isEmpty {
            let batch = Array(scrobbles.prefix(ScrobbleQueue.batch))
            do {
                try await lastFM.scrobble(batch, session: session)
            } catch let failure as LastFM.Failure where failure.needsSignIn {
                return .needsSignIn
            } catch let failure as LastFM.Failure where failure.isHopeless {
                // Dropped, rather than holding up everything after them forever.
            } catch {
                return .waiting
            }
            // Only added to while that was going on, so these are still the first.
            scrobbles.removeFirst(batch.count)
            save()
        }
        return .sent
    }

    private func save() {
        try? JSONEncoder().encode(scrobbles).write(to: file, options: .atomic)
    }
}
