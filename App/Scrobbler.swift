import Foundation
import Observation
import SafariServices
import SegueKit
import SwiftUI

/// Tells Last.fm what is playing and what has been listened to.
@MainActor
@Observable
final class Scrobbler {
    private(set) var session: LastFM.Session?
    private(set) var waiting = 0
    private(set) var problem: String?
    var isOn: Bool {
        didSet {
            UserDefaults.standard.set(!isOn, forKey: Scrobbler.off)
            send()
        }
    }

    /// Being approved on Last.fm's site.
    struct Approval: Identifiable {
        let id: String
        let url: URL
        fileprivate let lastFM: LastFM
    }

    private static let off = "scrobblingOff"
    private var lastFM: LastFM?
    private let queue: ScrobbleQueue

    init(player: Player) {
        queue = ScrobbleQueue(file: URL.applicationSupportDirectory.appending(path: "scrobbles.json"))
        isOn = !UserDefaults.standard.bool(forKey: Scrobbler.off)
        lastFM = (Keychain.load(.lastFMKeys) as LastFM.Keys?).map { LastFM(keys: $0) }
        session = Keychain.load(.lastFMSession)
        player.onStart = { [weak self] in self?.started($0, at: $1) }
        player.onListened = { [weak self] in self?.listened(to: $0, at: $1) }
    }

    func beginSignIn(_ keys: LastFM.Keys) async -> Approval? {
        let lastFM = LastFM(keys: keys)
        do {
            let token = try await lastFM.token()
            try Keychain.save(keys, as: .lastFMKeys)
            self.lastFM = lastFM
            problem = nil
            return Approval(id: token, url: lastFM.approval(of: token), lastFM: lastFM)
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    /// Once Last.fm's page has been closed, whether or not it was approved there.
    func finishSignIn(_ approval: Approval) async {
        do {
            let found = try await approval.lastFM.session(for: approval.id)
            try Keychain.save(found, as: .lastFMSession)
            session = found
            problem = nil
            send()
        } catch {
            problem = error.localizedDescription
        }
    }

    func signOut() {
        Keychain.remove(.lastFMSession)
        session = nil
    }

    /// The keys from last time, so signing in again doesn't mean finding them again.
    var hasKeys: Bool { lastFM != nil }
    func beginSignInAgain() async -> Approval? {
        guard let keys = Keychain.load(.lastFMKeys) as LastFM.Keys? else { return nil }
        return await beginSignIn(keys)
    }

    /// Sends whatever is waiting.
    func send() {
        Task {
            if isOn, let lastFM, let session, await queue.count > 0 {
                switch await queue.send(with: lastFM, session: session) {
                case .sent: problem = nil
                case .waiting: break
                case .needsSignIn:
                    signOut()
                    problem = "Last.fm wants you to sign in again. What you've played since is kept."
                }
            }
            waiting = await queue.count
        }
    }

    private func started(_ track: Track, at date: Date) {
        guard isOn, let lastFM, let session, let scrobble = Scrobble(track, started: date) else { return }
        // Only of interest while it's true, so not worth another go.
        Task { try? await lastFM.nowPlaying(scrobble, session: session) }
    }

    /// Kept while signed out as well, if there was ever an account to send them to.
    private func listened(to track: Track, at date: Date) {
        guard isOn, lastFM != nil, let scrobble = Scrobble(track, started: date) else { return }
        Task {
            await queue.add(scrobble)
            send()
        }
    }
}

struct ScrobblingSection: View {
    @Environment(Scrobbler.self) private var scrobbler
    @State private var apiKey = ""
    @State private var secret = ""
    @State private var isBusy = false
    @State private var approval: Scrobbler.Approval?
    /// Outlasts the sheet, which has cleared its own by the time it says it has gone.
    @State private var approving: Scrobbler.Approval?

    var body: some View {
        @Bindable var scrobbler = scrobbler
        Section {
            if let session = scrobbler.session {
                LabeledContent("Signed in as", value: session.name)
                Toggle("Scrobble", isOn: $scrobbler.isOn)
                if scrobbler.waiting > 0 { LabeledContent("Waiting to be sent", value: scrobbler.waiting.formatted()) }
                Button("Sign out", role: .destructive) { scrobbler.signOut() }
            } else if scrobbler.hasKeys {
                Button("Sign in") { signIn { await scrobbler.beginSignInAgain() } }.disabled(isBusy)
            }
            if scrobbler.session == nil {
                TextField("API key", text: $apiKey)
                SecureField("Shared secret", text: $secret)
                Button(scrobbler.hasKeys ? "Sign in with this key" : "Sign in") {
                    let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    let keys = LastFM.Keys(apiKey: trim(apiKey), secret: trim(secret))
                    signIn { await scrobbler.beginSignIn(keys) }
                }
                .disabled(isBusy || apiKey.isEmpty || secret.isEmpty)
            }
        } header: {
            Text("Last.fm")
        } footer: {
            if let problem = scrobbler.problem {
                Text(problem).foregroundStyle(.red)
            } else if scrobbler.session == nil {
                Text("Allow access on the page that opens, then close it.")
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .sheet(item: $approval) {
            guard let approved = approving else { return }
            approving = nil
            Task {
                await scrobbler.finishSignIn(approved)
                if scrobbler.session != nil { (apiKey, secret) = ("", "") }
            }
        } content: { approval in
            SafariView(url: approval.url).ignoresSafeArea()
        }
    }

    private func signIn(_ begin: @escaping () async -> Scrobbler.Approval?) {
        isBusy = true
        Task {
            approving = await begin()
            approval = approving
            isBusy = false
        }
    }
}

private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
