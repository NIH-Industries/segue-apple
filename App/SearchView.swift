import SegueKit
import SwiftUI

struct SearchView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("leastQuality") private var leastQuality = 0
    @State private var text = ""
    @State private var tracks: [Track] = []
    @State private var problem: String?
    @State private var showingQueue = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            List(tracks) { track in
                Button { player.add([track]) } label: { TrackRow(track: track) }
                    .disabled(!track.isPlayable)
                    .swipeActions(edge: .leading) {
                        Button("Next") { player.playNext(track) }.tint(.indigo)
                    }
                    .contextMenu {
                        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(track) }
                        Button("Queue the album", systemImage: "square.stack") { queueAlbum(of: track) }
                    }
            }
            .listStyle(.plain)
            .overlay {
                if let problem {
                    ContentUnavailableView("Search failed", systemImage: "exclamationmark.triangle", description: Text(problem))
                } else if tracks.isEmpty {
                    if text.isEmpty {
                        ContentUnavailableView("Search for something", systemImage: "music.note",
                                               description: Text("Tap a track to queue it, or hold it for the album."))
                    } else {
                        ContentUnavailableView.search(text: text)
                    }
                }
            }
            .navigationTitle("Segue")
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artist, album or title")
            .autocorrectionDisabled()
            .toolbar {
                Button("Settings", systemImage: "gearshape") { showingSettings = true }
            }
            .safeAreaInset(edge: .bottom) {
                NowPlayingBar { showingQueue = true }
            }
        }
        .task(id: "\(leastQuality) \(text)") { await search() }
        #if DEBUG
        .onAppear {
            let environment = ProcessInfo.processInfo.environment
            text = environment["SEGUE_SEARCH"] ?? text
            showingQueue = environment["SEGUE_SHOW_QUEUE"] != nil
        }
        #endif
        .sheet(isPresented: $showingQueue) { QueueView() }
        .sheet(isPresented: $showingSettings) { SettingsView() }
    }

    private func search() async {
        // Long enough to skip the searches for half typed words.
        try? await Task.sleep(for: .milliseconds(150))
        if Task.isCancelled { return }
        let library = model.library, words = text, least = leastQuality
        let found = await Task.detached { Result { try library.search(words, atLeast: least) } }.value
        if Task.isCancelled { return }
        switch found {
        case .success(let found): (tracks, problem) = (found, nil)
        case .failure(let error): (tracks, problem) = ([], error.localizedDescription)
        }
    }

    private func queueAlbum(of track: Track) {
        do { player.add(try model.library.album(of: track)) } catch { problem = error.localizedDescription }
    }
}

struct TrackRow: View {
    let track: Track

    var body: some View {
        HStack(spacing: 12) {
            CoverView(track: track).frame(width: 44, height: 44)
            VStack(alignment: .leading) {
                Text(track.title).lineLimit(1)
                Text("\(track.artist) · \(track.album)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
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
