import SegueKit
import SwiftUI

/// What is playing, on a phone on its side. That's most likely in a car, so
/// everything is big enough to read and hit at arm's length.
struct SidewaysView: View {
    @Environment(Player.self) private var player
    let search: () -> Void
    let openQueue: () -> Void

    var body: some View {
        if player.current == nil && player.queue.isEmpty && !player.isRandom {
            ContentUnavailableView {
                Label("Nothing playing", systemImage: "music.note")
            } description: {
                if let problem = player.problem { Text(problem).foregroundStyle(.red) }
            } actions: {
                HStack(spacing: 16) {
                    Button("Play anything", systemImage: "shuffle") { player.playRandom(true) }
                        .buttonStyle(.borderedProminent)
                    Button("Search", systemImage: "magnifyingglass", action: search)
                        .buttonStyle(.bordered)
                }
                .controlSize(.extraLarge)
            }
        } else {
            HStack(spacing: 28) {
                if let track = player.current?.track {
                    CoverView(track: track).aspectRatio(1, contentMode: .fit)
                }
                VStack(spacing: 0) {
                    shortcuts
                    Spacer(minLength: 4)
                    words
                    Spacer(minLength: 4)
                    if player.current != nil { progress }
                    Spacer(minLength: 4)
                    transport
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 8)
        }
    }

    private var shortcuts: some View {
        HStack(spacing: 12) {
            RandomToggle()
            Spacer()
            Button("Search", systemImage: "magnifyingglass", action: search).buttonStyle(.bordered)
            Button("Queue", systemImage: "list.bullet", action: openQueue).buttonStyle(.bordered)
        }
        .labelStyle(.iconOnly)
        .controlSize(.large)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(player.current?.track.title ?? (player.isPlaying ? "Fetching…" : "Nothing playing"))
                .font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.6)
            if let track = player.current?.track ?? player.queue.first?.track {
                Text(track.artist).font(.title2).foregroundStyle(.secondary).lineLimit(1)
            }
            if let problem = player.problem {
                Text(problem).font(.footnote).foregroundStyle(.red).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Not a slider, which would be too easy to knock. The queue has one.
    private var progress: some View {
        HStack(spacing: 12) {
            Text(clock(player.position))
            ProgressView(value: min(player.position, player.duration), total: max(player.duration, 1))
            Text(clock(player.duration))
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    private var transport: some View {
        HStack(spacing: 16) {
            Button { player.back() } label: {
                Label("Back", systemImage: "backward.fill").frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.bordered)
            .disabled(!player.canGoBack)
            Button { player.toggle() } label: {
                Label(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            Button { player.skip() } label: {
                Label("Skip", systemImage: "forward.fill").frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.bordered)
        }
        .labelStyle(.iconOnly)
        .font(.largeTitle)
        .buttonBorderShape(.roundedRectangle(radius: 20))
    }
}
