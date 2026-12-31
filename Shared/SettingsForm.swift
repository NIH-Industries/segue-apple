import SegueKit
import SwiftUI

/// Everything there is to set, for a phone to put on a screen and a Mac in a window.
struct SettingsForm: View {
    @Environment(Model.self) private var model
    @AppStorage("leastQuality") private var leastQuality = 0

    var body: some View {
        Form {
            SourceSection()
            Section {
                if let manifest = model.installed?.manifest {
                    LabeledContent("Tracks", value: manifest.tracks.formatted())
                    LabeledContent("Published", value: manifest.published.formatted(date: .abbreviated, time: .shortened))
                }
                Button(model.isUpdating ? "Checking…" : "Check for a newer one") { Task { await model.update() } }
                    .disabled(model.isUpdating)
            } header: {
                Text("Library")
            } footer: {
                if let problem = model.updateProblem { Text(problem).foregroundStyle(.red) }
            }
            DownloadsSection()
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
            ScrobblingSection()
            Section { Link("Privacy policy", destination: Source.privacyAddress) }
        }
        .approvesLastFM(for: model.scrobbler)
    }
}

extension View {
    /// For keys, which a phone would otherwise capitalise and correct.
    func plainTyping() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}
