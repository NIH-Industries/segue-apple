import SegueKit
import SwiftUI

/// What can be done about playing a track with no signal, for the menu it gets when held.
struct DownloadButtons: View {
    @Environment(Model.self) private var model
    let track: Track

    var body: some View {
        switch model.downloads.state(of: track) {
        case .none:
            Button("Download", systemImage: "arrow.down.circle") { model.downloads.add([track]) }
                .disabled(!track.isPlayable)
        case .waiting:
            Button("Cancel download", systemImage: "xmark.circle") { model.downloads.remove([track]) }
        case .saved:
            Button("Remove download", systemImage: "trash", role: .destructive) { model.downloads.remove([track]) }
        }
        Button("Download the album", systemImage: "square.and.arrow.down.on.square") {
            model.downloads.add(model.wholeAlbum(of: track))
        }
        if model.downloads.state(of: track) != .none {
            Button("Remove the album's downloads", systemImage: "trash", role: .destructive) {
                model.downloads.remove(model.wholeAlbum(of: track))
            }
        }
    }
}

/// Whether a track is here to be played with no signal, or on its way.
struct DownloadMark: View {
    @Environment(Model.self) private var model
    let track: Track

    var body: some View {
        switch model.downloads.state(of: track) {
        case .none: EmptyView()
        case .waiting: Image(systemName: "arrow.down.circle.dotted").foregroundStyle(.secondary).accessibilityLabel("Waiting to download")
        case .saved: Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green).accessibilityLabel("Downloaded")
        }
    }
}

struct NothingDownloadedView: View {
    var body: some View {
        ContentUnavailableView("Nothing downloaded", systemImage: "arrow.down.circle",
                               description: Text("There's no internet. Tracks and albums downloaded while there is can be played without it."))
    }
}

struct DownloadsSection: View {
    @Environment(Model.self) private var model
    @State private var removing = false
    @State private var elsewhere: Int64 = 0

    var body: some View {
        let downloads = model.downloads
        Section {
            LabeledContent("Tracks", value: downloads.count.formatted())
            LabeledContent("Size", value: downloads.bytes.formatted(.byteCount(style: .file)))
            if elsewhere > 0 {
                LabeledContent("Size from all sources", value: (downloads.bytes + elsewhere).formatted(.byteCount(style: .file)))
            }
            if !downloads.waiting.isEmpty {
                LabeledContent("Still to come", value: downloads.waiting.count.formatted())
                if downloads.problem != nil { Button("Try again") { downloads.resume() } }
            }
            Button("Remove them all", role: .destructive) { removing = true }
                .disabled(downloads.count == 0 && downloads.waiting.isEmpty)
                .confirmationDialog("Remove every download?", isPresented: $removing) {
                    Button("Remove them all", role: .destructive) { downloads.removeAll() }
                }
        } header: {
            Text("Downloads")
        } footer: {
            if let problem = downloads.problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("Kept for when there's no internet, when they are all that search and random play find."
                    + (elsewhere > 0 ? " To see or remove another source's, change to it." : ""))
            }
        }
        .task(id: model.source.id) {
            let source = model.source
            elsewhere = await Task.detached { Place.bytesElsewhere(than: source) }.value
        }
    }
}
