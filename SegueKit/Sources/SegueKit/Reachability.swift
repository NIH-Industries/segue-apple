import Foundation
import Network
import Observation

/// Whether where the music is kept can be reached. Being on a network isn't enough to go by,
/// as a plane's or a car's may lead nowhere, so it asks for something too.
@MainActor
@Observable
public final class Reachability {
    public struct Offline: Error, LocalizedError {
        public init() {}
        public var errorDescription: String? { "There's no internet" }
    }

    public private(set) var isOffline = false
    @ObservationIgnored public var onChange: (Bool) -> Void = { _ in }

    @ObservationIgnored private var probe: @Sendable () async -> Bool
    @ObservationIgnored private let every: Duration
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var hasNetwork = true
    @ObservationIgnored private var checking: Task<Void, Never>?

    public init(every: Duration = .seconds(30), probe: @escaping @Sendable () async -> Bool) {
        self.every = every
        self.probe = probe
    }

    deinit { monitor.cancel() }

    /// Asks for something else from now on.
    public func use(probe: @escaping @Sendable () async -> Bool) {
        self.probe = probe
        checking?.cancel()
        checking = nil
        check()
    }

    /// Any answer at all will do, even a refusal.
    public nonisolated static func answers(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        return (try? await URLSession.shared.data(for: request)) != nil
    }

    public func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let hasNetwork = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(hasNetwork) }
        }
        monitor.start(queue: .main)
    }

    func networkChanged(_ hasNetwork: Bool) {
        self.hasNetwork = hasNetwork
        checking?.cancel()
        checking = nil
        if hasNetwork { check() } else { become(offline: true) }
    }

    /// Finds out for sure, and keeps asking for as long as there's no answer.
    public func check() {
        guard hasNetwork, checking == nil else { return }
        checking = Task { [weak self, probe, every] in
            while true {
                let answered = await probe()
                if Task.isCancelled { return }
                self?.become(offline: !answered)
                if answered { break }
                try? await Task.sleep(for: every)
                if Task.isCancelled || self == nil { return }
            }
            self?.checking = nil
        }
    }

    private func become(offline: Bool) {
        guard offline != isOffline else { return }
        isOffline = offline
        onChange(offline)
    }
}
