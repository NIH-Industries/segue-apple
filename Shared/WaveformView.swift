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
    /// Which way a drag set off. Up or down is for whatever it's in to scroll.
    private final class Direction {
        private var start: CGPoint?
        private var isAlong = false

        func isAlong(_ value: DragGesture.Value) -> Bool {
            if start != value.startLocation {
                start = value.startLocation
                isAlong = abs(value.translation.width) >= abs(value.translation.height)
            }
            return isAlong
        }
    }

    @Environment(Player.self) private var player
    /// Only for showing where it would go. It's forgotten by itself if the drag is taken
    /// over, but also before onEnded is told of the end of one, which can't go by it.
    @GestureState private var target: Double?
    @State private var direction = Direction()
    /// Where a pointer or a Pencil is held over it, to see where pressing would go.
    @State private var hover: Double?
    let waveform: Waveform

    private var position: Double { target ?? player.position }

    var body: some View {
        HStack(spacing: 8) {
            Text(clock(position)).monospacedDigit()
            GeometryReader { space in
                WaveformView(waveform: waveform, cues: player.cues, position: position)
                    .contentShape(.rect)
                    .onTapGesture { player.seek(to: seconds(at: $0.x, of: space.size.width)) }
                    .gesture(DragGesture(minimumDistance: 8).updating($target) { value, target, _ in
                        if direction.isAlong(value) { target = seconds(at: value.location.x, of: space.size.width) }
                    }.onEnded { value in
                        if direction.isAlong(value) { player.seek(to: seconds(at: value.location.x, of: space.size.width)) }
                    })
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { hover = point.x } else { hover = nil }
                    }
                    .overlay(alignment: .topLeading) {
                        if let marked = target ?? hover.map({ seconds(at: $0, of: space.size.width) }) {
                            marker(at: marked, in: space.size)
                        }
                    }
            }
            Text(clock(player.duration)).monospacedDigit()
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { player.position }, set: { player.seek(to: $0) }), in: 0...max(player.duration, 1)) {
                Text("Position")
            }
            .accessibilityValue("\(clock(player.position)) of \(clock(player.duration))")
        }
    }

    /// On a phone or iPad it stands clear of the finger, which covers the rest.
    private func marker(at target: Double, in size: CGSize) -> some View {
        #if os(iOS)
        let (above, font) = (44.0, Font.title3)
        #else
        let (above, font) = (14.0, Font.callout)
        #endif
        let x = target / waveform.seconds * size.width
        return ZStack(alignment: .topLeading) {
            Capsule().fill(.tint).frame(width: 3, height: size.height + above).position(x: x, y: (size.height - above) / 2)
            Text(clock(target)).font(font.bold()).monospacedDigit().foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.tint, in: .capsule)
                .fixedSize()
                .position(x: x, y: -above)
        }
        .allowsHitTesting(false)
    }

    /// Only ever somewhere that's played.
    private func seconds(at x: Double, of width: Double) -> Double {
        min(max(x / max(width, 1) * waveform.seconds, player.cues.start), player.cues.finish)
    }
}
