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
                    PositionBar(height: 20)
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
            Button("Back", systemImage: "backward.fill") { player.back() }
                .frame(width: 44, height: 44)
                .disabled(!player.canGoBack)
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
                            // In with these, as a list cuts off what sticks out of a row and its marker does.
                            PositionSlider().font(.footnote).padding(.top, 8)
                        }
                        .frame(maxWidth: .infinity)
                        TransportButtons().buttonStyle(.borderless).frame(maxWidth: .infinity)
                    }
                }
                Section {
                    ForEach(player.queue) { item in
                        TrackRow(track: item.track).contextMenu { DownloadButtons(track: item.track) }
                    }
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsForm()
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// The wall of covers, over everything but what's playing.
struct RouletteScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showingQueue = false

    var body: some View {
        VStack(spacing: 0) {
            RouletteView { UIApplication.shared.applicationState == .active }
                .ignoresSafeArea(edges: [.top, .horizontal])
                .overlay(alignment: .topTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: .circle)
                        .padding()
                }
            NowPlayingBar { showingQueue = true }
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingQueue) { QueueView() }
    }
}
