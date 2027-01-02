import SegueKit
import SwiftUI

/// The whole of the playing track: what has been played in one colour, what's
/// to come in another, and what isn't played at all faint.
struct WaveformView: View {
    private static let bar = 2.0
    private static let pitch = 3.0

    let waveform: Waveform
    let cues: Cues
    let position: Double

    var body: some View {
        Canvas { context, size in
            let heights = waveform.heights(Int(size.width / WaveformView.pitch))
            var (played, toCome, leftOut) = (Path(), Path(), Path())
            for (index, height) in heights.enumerated() {
                let tall = max(height * size.height, WaveformView.bar)
                let x = Double(index) * size.width / Double(heights.count)
                let bar = CGRect(x: x, y: (size.height - tall) / 2, width: WaveformView.bar, height: tall)
                let time = (Double(index) + 0.5) * waveform.seconds / Double(heights.count)
                let corner = CGSize(width: WaveformView.bar / 2, height: WaveformView.bar / 2)
                if !cues.plays(at: time) {
                    leftOut.addRoundedRect(in: bar, cornerSize: corner)
                } else if time <= position {
                    played.addRoundedRect(in: bar, cornerSize: corner)
                } else {
                    toCome.addRoundedRect(in: bar, cornerSize: corner)
                }
            }
            context.fill(played, with: .style(.tint))
            context.fill(toCome, with: .style(.secondary))
            context.fill(leftOut, with: .style(.quaternary))
        }
        .accessibilityHidden(true)
    }
}

/// How far through the track it is, for looking at only.
struct PositionBar: View {
    @Environment(Player.self) private var player
    let height: Double

    var body: some View {
        if let waveform = player.waveform {
            WaveformView(waveform: waveform, cues: player.cues, position: player.position).frame(height: height)
        } else {
            ProgressView(value: min(player.position, player.duration), total: max(player.duration, 1))
        }
    }
}

/// A waveform to drag along, or tap, to move through the track.
struct WaveformSlider: View {
    private enum Drag {
        case idle
        /// Up or down, which is for whatever it's in to scroll.
        case scrolling
        case to(Double)
    }

    @Environment(Player.self) private var player
    /// Goes back to idle by itself if the drag is taken over.
    @GestureState private var drag = Drag.idle
    let waveform: Waveform

    private var position: Double {
        if case .to(let position) = drag { return position }
        return player.position
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(clock(position)).monospacedDigit()
            GeometryReader { space in
                WaveformView(waveform: waveform, cues: player.cues, position: position)
                    .contentShape(.rect)
                    .onTapGesture { player.seek(to: seconds(at: $0.x, of: space.size.width)) }
                    .gesture(DragGesture(minimumDistance: 8).updating($drag) { value, drag, _ in
                        switch drag {
                        case .scrolling: return
                        case .idle where abs(value.translation.height) > abs(value.translation.width): drag = .scrolling
                        default: drag = .to(seconds(at: value.location.x, of: space.size.width))
                        }
                    }.onEnded { value in
                        if case .to = drag { player.seek(to: seconds(at: value.location.x, of: space.size.width)) }
                    })
            }
            Text(clock(player.duration)).monospacedDigit()
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { player.position }, set: { player.seek(to: $0) }), in: 0...max(player.duration, 1)) {
                Text("Position")
            }
        }
    }

    /// Only ever somewhere that's played.
    private func seconds(at x: Double, of width: Double) -> Double {
        min(max(x / max(width, 1) * waveform.seconds, player.cues.start), player.cues.finish)
    }
}
