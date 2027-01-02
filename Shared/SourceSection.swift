import SegueKit
import SwiftUI

/// Where the music comes from. Choosing one that has been set up changes to it
/// there and then, and any other once it's been filled in and found to work.
struct SourceSection: View {
    @Environment(Model.self) private var model
    @State private var kind = Source.Kind.demo
    @State private var isChanging = false
    @State private var isBusy = false
    @State private var isForgetting = false
    @State private var isShowingCode = false
    @State private var problem: String?
    /// Works, but for anyone, so it isn't used without asking.
    @State private var exposed: Source?

    @State private var server = ""
    @State private var region = ""
    @State private var bucket = ""
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        // What is in use goes first, since it needn't have been saved when trying things out.
        let saved = model.source.kind == kind ? model.source : SavedSources.load(kind)
        Section {
            Picker("Source", selection: $kind) {
                ForEach(Source.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(isBusy)
            if kind == .demo {
                Link("How to play your own music", destination: Source.guideAddress)
                #if os(iOS)
                // It takes the computer the music is on.
                ShareLink("Send that to your computer", item: Source.guideAddress)
                #endif
                Link("Who made this music", destination: Source.demoAddress)
            } else if let saved, !isChanging {
                if let detail = saved.detail { LabeledContent(detail.label, value: detail.value) }
                Button("Show a code for another device") { Task { await showCode() } }
                    .sheet(isPresented: $isShowingCode) { SourceCodeView(source: saved) }
                Button("Change") { isChanging = true }
                Button("Forget", role: .destructive) { isForgetting = true }
                    .confirmationDialog("Forget \(kind.title), and remove what was downloaded from it?",
                                        isPresented: $isForgetting, titleVisibility: .visible) {
                        Button("Forget", role: .destructive) { forget() }
                    }
            } else {
                fields
                Button(isBusy ? "Checking…" : "Check and save") { Task { await save() } }
                    .disabled(isBusy || entered == nil)
                    .confirmationDialog(Source.exposedTitle, isPresented: isAsking, titleVisibility: .visible, presenting: exposed) { source in
                        Button("Use it anyway", role: .destructive) { Task { await use(source) } }
                    } message: { _ in
                        Text(Source.exposedMessage)
                    }
                if saved != nil { Button("Keep what's saved") { clear() }.disabled(isBusy) }
            }
        } header: {
            Text("Music")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(kind.help)
            }
        }
        .plainTyping()
        .onAppear {
            kind = model.source.kind
            #if DEBUG
            if ProcessInfo.processInfo.environment["SEGUE_SHOW_CODE"] != nil { Task { await showCode() } }
            #endif
        }
        .onChange(of: kind) {
            clear()
            guard kind != model.source.kind, let saved = SavedSources.load(kind) else { return }
            do { try model.change(to: saved) } catch { problem = error.localizedDescription }
        }
    }

    @ViewBuilder private var fields: some View {
        switch kind {
        case .demo: EmptyView()
        case .backblaze:
            TextField("Key ID", text: $user)
            SecureField("Application key", text: $password)
        case .s3:
            TextField("Server, such as s3.eu-west-1.amazonaws.com", text: $server)
            TextField("Region, if it has them", text: $region)
            TextField("Bucket", text: $bucket)
            TextField("Access key ID", text: $user)
            SecureField("Secret access key", text: $password)
        case .web:
            TextField("Address", text: $server)
            TextField("Name, if it needs one", text: $user)
            SecureField("Password, if it needs one", text: $password)
        }
    }

    /// What has been typed, once there's enough of it.
    private var entered: Source? {
        let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let (user, key) = (trim(user), trim(password))
        switch kind {
        case .demo: return nil
        case .backblaze:
            return user.isEmpty || key.isEmpty ? nil : .backblaze(B2Credentials(keyID: user, applicationKey: key))
        case .s3:
            if trim(bucket).isEmpty || user.isEmpty || key.isEmpty { return nil }
            return S3Bucket(server: server, region: trim(region), name: trim(bucket), keyID: user, secret: key).map(Source.s3)
        case .web:
            // A password may well have spaces in it.
            return WebAddress(server, user: user, password: password).map(Source.web)
        }
    }

    private var isAsking: Binding<Bool> { Binding { exposed != nil } set: { if !$0 { exposed = nil } } }

    private func save() async {
        guard let entered else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            if try await model.check(entered) { exposed = entered } else { await use(entered) }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func use(_ source: Source) async {
        do {
            try await model.use(source)
            clear()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// It holds the key or password, which the settings never show otherwise.
    private func showCode() async {
        problem = nil
        #if os(iOS)
        let reason = "Show a code that holds your key or password"
        #else
        // Which follows "Segue is trying to".
        let reason = "show a code that holds your key or password"
        #endif
        do {
            isShowingCode = try await Owner.isHere(to: reason)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func forget() {
        do {
            try model.forget(kind)
            kind = model.source.kind
        } catch {
            problem = error.localizedDescription
        }
    }

    private func clear() {
        (server, region, bucket, user, password) = ("", "", "", "", "")
        (isChanging, problem) = (false, nil)
    }
}

private extension Source {
    var detail: (label: String, value: String)? {
        switch self {
        case .demo: nil
        case .backblaze(let credentials): ("Key ID", credentials.keyID)
        case .s3(let bucket): ("Bucket", bucket.name)
        case .web(let address): ("Address", address.url.absoluteString)
        }
    }
}

extension Source.Kind {
    var title: String {
        switch self {
        case .demo: "Demo"
        case .backblaze: "Backblaze B2"
        case .s3: "S3"
        case .web: "Web address"
        }
    }

    var help: String {
        switch self {
        case .demo: "Only a demo: a few Creative Commons tracks, which are free to share. Choose another source to play your own, and keep it private."
        case .backblaze: "Use a read-only key restricted to the music bucket, and keep the bucket private."
        case .s3: "Amazon, or anything that works like it: R2, Wasabi, MinIO. Use a read-only key that reaches only the music bucket."
        case .web: "A folder on a web server or WebDAV, with what segue publish makes inside it. Have it ask for a name and password: don't put your collection on the internet for anyone to take."
        }
    }
}
