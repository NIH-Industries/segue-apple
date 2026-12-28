import SegueKit
import SwiftUI

struct NowPlayingBar: View {
    @Environment(Player.self) private var player
    let open: () -> Void

    var body: some View {
        if player.current != nil || !player.queue.isEmpty || player.problem != nil {
            VStack(spacing: 8) {
                if let problem = player.problem {
                    Text(problem).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 12) {
                    if let track = player.current?.track { CoverView(track: track).frame(width: 48, height: 48) }
                    Button(action: open) {
                        VStack(alignment: .leading) {
                            Text(player.current?.track.title ?? (player.isWaiting ? "Fetching…" : "Nothing playing")).lineLimit(1)
                            Text(player.current?.track.artist ?? player.queue.first?.track.title ?? "")
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the queue")
                    TransportButtons()
                }
                if player.current != nil {
                    ProgressView(value: min(player.position, player.duration), total: max(player.duration, 1))
                }
            }
            .padding()
            .background(.bar)
        }
    }
}

struct TransportButtons: View {
    @Environment(Player.self) private var player

    var body: some View {
        HStack(spacing: 4) {
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
                .frame(width: 44, height: 44)
            Button("Skip", systemImage: "forward.fill") { player.skip() }
                .frame(width: 44, height: 44)
        }
        .labelStyle(.iconOnly)
        .font(.title2)
    }
}

struct QueueView: View {
    /// Always there next to the search, rather than put up over it.
    var isBeside = false
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height
    @State private var scrubbing: Double?

    var body: some View {
        NavigationStack {
            List {
                if let problem = player.problem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
                if player.isWaiting { Text("Fetching…").foregroundStyle(.secondary) }
                if let track = player.current?.track {
                    Section("Playing") {
                        VStack {
                            // It would fill the screen of a phone on its side, which has shown it already.
                            if height != .compact {
                                CoverView(track: track).aspectRatio(1, contentMode: .fit).frame(maxWidth: isBeside ? 360 : 240)
                            }
                            Text(track.title).font(.headline).multilineTextAlignment(.center)
                            Text("\(track.artist) · \(track.album)").font(.subheadline).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        Slider(value: Binding(get: { scrubbing ?? min(player.position, player.duration) }, set: { scrubbing = $0 }),
                               in: 0...max(player.duration, 1)) {
                            Text("Position")
                        } minimumValueLabel: {
                            Text(clock(scrubbing ?? player.position)).monospacedDigit()
                        } maximumValueLabel: {
                            Text(clock(player.duration)).monospacedDigit()
                        } onEditingChanged: { editing in
                            if !editing, let position = scrubbing {
                                player.seek(to: position)
                                scrubbing = nil
                            }
                        }
                        .font(.footnote)
                        TransportButtons().buttonStyle(.borderless).frame(maxWidth: .infinity)
                    }
                }
                Section {
                    ForEach(player.queue) { TrackRow(track: $0.track) }
                        .onDelete { player.remove(at: $0) }
                        .onMove { player.move(from: $0, to: $1) }
                    if player.queue.isEmpty { Text("Nothing queued").foregroundStyle(.secondary) }
                } header: {
                    HStack {
                        Text("Up next")
                        Spacer()
                        RandomToggle().labelStyle(.iconOnly)
                    }
                } footer: {
                    if player.isRandom { Text("Playing at random. Anything you queue goes ahead of it.") }
                }
            }
            .navigationTitle(isBeside ? "" : "Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                if !isBeside { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            }
        }
    }
}

struct SettingsView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("leastQuality") private var leastQuality = 0
    @State private var keyID = ""
    @State private var applicationKey = ""
    @State private var checking = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let manifest = model.installed?.manifest {
                        LabeledContent("Tracks", value: manifest.tracks.formatted())
                        LabeledContent("Published", value: manifest.published.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button(model.isUpdating ? "Checking…" : "Check for a newer one") { Task { await model.update() } }
                        .disabled(model.isUpdating || model.credentials == nil)
                } header: {
                    Text("Library")
                } footer: {
                    if let problem = model.updateProblem { Text(problem).foregroundStyle(.red) }
                }
                Section {
                    Picker("Search and random play", selection: $leastQuality) {
                        Text("Everything").tag(0)
                        Text("160k and better").tag(160)
                        Text("192k and better").tag(192)
                        Text("256k and better").tag(256)
                        Text("Lossless").tag(1411)
                    }
                } header: {
                    Text("Audio quality")
                } footer: {
                    Text("Goes by how a track sounds, not the bitrate it claims. Queueing an album still queues all of it.")
                }
                Section {
                    TextField("Key ID", text: $keyID)
                    SecureField("Application key", text: $applicationKey)
                    Button(checking ? "Checking…" : "Save") { Task { await save() } }
                        .disabled(checking || keyID.isEmpty || applicationKey.isEmpty)
                } header: {
                    Text("Backblaze")
                } footer: {
                    Text(result ?? (model.credentials == nil ? "Use a read-only key restricted to the music bucket."
                        : "A key is saved. Enter another to replace it."))
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                ScrobblingSection()
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .approvesLastFM(for: model.scrobbler)
    }

    private func save() async {
        checking = true
        defer { checking = false }
        do {
            let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
            let bucket = try await model.use(B2Credentials(keyID: trim(keyID), applicationKey: trim(applicationKey)))
            (keyID, applicationKey) = ("", "")
            result = "Connected to \(bucket)."
        } catch {
            result = error.localizedDescription
        }
    }
}
