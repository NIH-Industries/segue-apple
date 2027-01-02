import SegueKit
import SwiftUI

struct TrackRow: View {
    let track: Track
    var coverSize = 44.0

    var body: some View {
        HStack(spacing: 12) {
            CoverView(track: track).frame(width: coverSize, height: coverSize)
            VStack(alignment: .leading) {
                Text(track.title).lineLimit(1)
                Text("\(track.artist) · \(track.album)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            DownloadMark(track: track).font(.subheadline)
            VStack(alignment: .trailing) {
                Text(clock(track.length)).foregroundStyle(.secondary)
                if let quality = track.quality { Text(quality).foregroundStyle(qualityColor) }
            }
            .font(.subheadline)
            .monospacedDigit()
        }
        .contentShape(.rect)
    }

    /// Red would let a radio show down, and orange might, as segue search has it.
    private var qualityColor: Color {
        switch track.kbps ?? 0 {
        case ..<160: .red
        case ..<192: .orange
        default: .secondary
        }
    }
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(seconds, 0))
    return String(format: "%d:%02d", whole / 60, whole % 60)
}

struct RandomToggle: View {
    @Environment(Player.self) private var player

    var body: some View {
        Toggle("Random play", systemImage: "shuffle",
               isOn: Binding(get: { player.isRandom }, set: { player.playRandom($0) }))
            .toggleStyle(.button)
    }
}

/// How far through the track it is, which can be dragged.
struct PositionSlider: View {
    var waveformHeight = 48.0
    @Environment(Player.self) private var player
    @State private var scrubbing: Double?

    var body: some View {
        if let waveform = player.waveform {
            WaveformSlider(waveform: waveform).frame(height: waveformHeight)
        } else {
            slider
        }
    }

    private var slider: some View {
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
    }
}

/// Until there is a library, which takes a download.
struct NoLibraryView: View {
    @Environment(Model.self) private var model
    let openSettings: () -> Void

    var body: some View {
        if model.isUpdating {
            ProgressView("Fetching the library…")
        } else {
            ContentUnavailableView {
                Label("No library yet", systemImage: "music.note.list")
            } description: {
                Text(model.updateProblem ?? "It hasn't been fetched yet.")
            } actions: {
                Button("Try again") { Task { await model.update() } }
                Button("Choose where the music is", action: openSettings)
            }
        }
    }
}
