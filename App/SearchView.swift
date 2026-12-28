import SegueKit
import SwiftUI

/// What to play, beside what is playing where there is room for both.
struct SearchView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @AppStorage("leastQuality") private var leastQuality = 0
    @State private var text = ""
    @State private var tracks: [Track] = []
    @State private var problem: String?
    @State private var showingQueue = false
    @State private var showingSettings = false
    /// On a phone on its side, which shows what is playing until asked to search.
    @State private var searchingSideways = false

    /// An iPad, unless it's sharing its screen and has been left a narrow part of it.
    private var isWide: Bool { width == .regular && !isSideways }

    /// A phone on its side. The biggest are as wide as an iPad then, but no phone is as tall.
    private var isSideways: Bool { height == .compact }

    var body: some View {
        HStack(spacing: 0) {
            // Without a library, search is what says how to get one.
            if isSideways, !searchingSideways, model.installed != nil {
                SidewaysView(search: { searchingSideways = true }, openQueue: { showingQueue = true })
            } else {
                search
            }
            if isWide {
                Divider().ignoresSafeArea()
                QueueView(isBeside: true)
                    .containerRelativeFrame(.horizontal) { width, _ in min(max(width * 0.42, 340), 480) }
            }
        }
        .onChange(of: isSideways) { searchingSideways = false }
        .onChange(of: isWide) { showingQueue = false }
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active else { return }
            model.scrobbler.send()
            Task { await model.update() }
        }
        .task(id: "\(model.installed?.library.lastPathComponent ?? "") \(leastQuality) \(text)") { await find() }
        #if DEBUG
        .onAppear {
            let environment = ProcessInfo.processInfo.environment
            text = environment["SEGUE_SEARCH"] ?? text
            searchingSideways = environment["SEGUE_SEARCH"] != nil
            showingQueue = environment["SEGUE_SHOW_QUEUE"] != nil && !isWide
            showingSettings = environment["SEGUE_SHOW_SETTINGS"] != nil
        }
        #endif
        .sheet(isPresented: $showingQueue) { QueueView() }
        .sheet(isPresented: $showingSettings) { SettingsView() }
    }

    private var search: some View {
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
                } else if model.installed == nil {
                    NoLibraryView { showingSettings = true }
                } else if tracks.isEmpty {
                    if text.isEmpty {
                        ContentUnavailableView {
                            Label("Search for something", systemImage: "music.note")
                        } description: {
                            Text("Tap a track to queue it, or hold it for the album.")
                        } actions: {
                            if !player.isRandom {
                                Button("Play anything", systemImage: "shuffle") { player.playRandom(true) }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                    } else {
                        ContentUnavailableView.search(text: text)
                    }
                }
            }
            .navigationTitle("Segue")
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artist, album or title")
            .autocorrectionDisabled()
            .toolbar {
                if model.installed != nil, !isWide {
                    ToolbarItem(placement: .topBarLeading) { RandomToggle() }
                }
                if isSideways, model.installed != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Playing", systemImage: "play.square") { searchingSideways = false }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // On its side, the keyboard leaves no room for it.
                if !isWide, !isSideways { NowPlayingBar { showingQueue = true } }
            }
        }
    }

    private func find() async {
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

struct RandomToggle: View {
    @Environment(Player.self) private var player

    var body: some View {
        Toggle("Random play", systemImage: "shuffle",
               isOn: Binding(get: { player.isRandom }, set: { player.playRandom($0) }))
            .toggleStyle(.button)
    }
}

/// Until there is a library on the phone, which takes a key and a download.
private struct NoLibraryView: View {
    @Environment(Model.self) private var model
    let openSettings: () -> Void

    var body: some View {
        if model.isUpdating {
            ProgressView("Fetching the library…")
        } else {
            ContentUnavailableView {
                Label("No library yet", systemImage: "music.note.list")
            } description: {
                Text(model.credentials == nil ? "Add a Backblaze key and it will be fetched from there."
                    : model.updateProblem ?? "It hasn't been fetched yet.")
            } actions: {
                if model.credentials == nil {
                    Button("Open settings", action: openSettings)
                } else {
                    Button("Try again") { Task { await model.update() } }
                }
            }
        }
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
