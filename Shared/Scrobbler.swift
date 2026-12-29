import Foundation
import Observation
import SegueKit
import SwiftUI
#if os(iOS)
import SafariServices
#endif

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

    /// Set while Last.fm's page is to be shown.
    var approval: Approval?
    /// Outlasts the page, which has cleared its own by the time it says it has gone.
    private var approving: Approval?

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

    /// Only kept once Last.fm has said they are right.
    func use(_ keys: LastFM.Keys) async -> Bool {
        let lastFM = LastFM(keys: keys)
        do {
            try await lastFM.check()
            try Keychain.save(keys, as: .lastFMKeys)
            self.lastFM = lastFM
            problem = nil
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    func beginSignIn() async {
        guard let lastFM else { return }
        do {
            let token = try await lastFM.token()
            problem = nil
            approving = Approval(id: token, url: lastFM.approval(of: token), lastFM: lastFM)
            approval = approving
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Once Last.fm's page has been closed, whether or not it was approved there.
    func finishSignIn() async {
        guard let approved = approving else { return }
        approving = nil
        do {
            let found = try await approved.lastFM.session(for: approved.id)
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

    /// Kept after signing out, so signing in again doesn't mean finding them again.
    var hasKeys: Bool { lastFM != nil }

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
    #if os(macOS)
    private static let signInHelp = "Your key is saved. Sign in, allow access on the page that opens, then come back here."
    #else
    private static let signInHelp = "Your key is saved. Sign in, allow access on the page that opens, then close it."
    #endif

    @Environment(Scrobbler.self) private var scrobbler
    @State private var apiKey = ""
    @State private var secret = ""
    @State private var isBusy = false
    @State private var isChanging = false

    var body: some View {
        @Bindable var scrobbler = scrobbler
        Section {
            if let session = scrobbler.session {
                LabeledContent("Signed in as", value: session.name)
                Toggle("Scrobble", isOn: $scrobbler.isOn)
                if scrobbler.waiting > 0 { LabeledContent("Waiting to be sent", value: scrobbler.waiting.formatted()) }
                Button("Sign out", role: .destructive) { scrobbler.signOut() }
            } else if scrobbler.hasKeys {
                Button("Sign in") { busily { await scrobbler.beginSignIn() } }.disabled(isBusy)
                Button(isChanging ? "Keep the saved key" : "Use another key") { isChanging.toggle() }.disabled(isBusy)
            }
            if scrobbler.session == nil, !scrobbler.hasKeys || isChanging {
                TextField("API key", text: $apiKey)
                SecureField("Shared secret", text: $secret)
                Button(isBusy ? "Checking…" : "Check and save") {
                    let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    let keys = LastFM.Keys(apiKey: trim(apiKey), secret: trim(secret))
                    busily { if await scrobbler.use(keys) { (apiKey, secret, isChanging) = ("", "", false) } }
                }
                .disabled(isBusy || apiKey.isEmpty || secret.isEmpty)
            }
        } header: {
            Text("Last.fm")
        } footer: {
            if let problem = scrobbler.problem {
                Text(problem).foregroundStyle(.red)
            } else if scrobbler.session == nil {
                Text(scrobbler.hasKeys ? ScrobblingSection.signInHelp
                    : "Enter the key and secret of a Last.fm API account.")
            }
        }
        .plainTyping()
    }

    private func busily(_ work: @escaping () async -> Void) {
        isBusy = true
        Task {
            await work()
            isBusy = false
        }
    }
}

extension View {
    /// Shows Last.fm's page. Not for the section itself, whose rows change as
    /// signing in gets under way and would take the page away with them.
    func approvesLastFM(for scrobbler: Scrobbler) -> some View {
        @Bindable var scrobbler = scrobbler
        return sheet(item: $scrobbler.approval) {
            Task { await scrobbler.finishSignIn() }
        } content: { approval in
            #if os(macOS)
            BrowserView(url: approval.url)
            #else
            SafariView(url: approval.url).ignoresSafeArea()
            #endif
        }
    }
}

#if os(macOS)
/// Last.fm's page opens in the browser, and this waits for it to be dealt with there.
private struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let url: URL

    var body: some View {
        VStack(spacing: 16) {
            Text("Allow access on Last.fm's page in your browser, then carry on here.").multilineTextAlignment(.center)
            HStack {
                Button("Open it again") { openURL(url) }
                Button("Carry on") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 320)
        .onAppear { openURL(url) }
    }
}
#else
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif
