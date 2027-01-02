import SegueKit
import SwiftUI

/// What is playing, over the search, over whichever of the results and the queue is wanted.
struct PopoverView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("leastQuality") private var leastQuality = 0
    let opening: Opening
    let openSettings: () -> Void
    let openRoulette: () -> Void
    let close: () -> Void
    @State private var text = ""
    @State private var tracks: [Track] = []
    @State private var selected = 0
    @State private var problem: String?
    /// What was last queued, as there's little else to show for it.
    @State private var queued: String?
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            NowPlayingView().padding(12)
            Divider()
            if model.installed == nil {
                NoLibraryView(openSettings: openSettings).frame(maxHeight: .infinity)
            } else {
                searchField
                Divider()
                Group {
                    if text.isEmpty, !showsDownloads { QueueList() } else { results }
                }
                .frame(maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: opening.count, initial: true) { isSearching = true }
        .onExitCommand(perform: leave)
        .task(id: "\(model.searchable) \(leastQuality) \(text)") { await find() }
        .task(id: queued) {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { queued = nil }
        }
        #if DEBUG
        .onAppear { text = ProcessInfo.processInfo.environment["SEGUE_SEARCH"] ?? text }
        #endif
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Artist, album or title", text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($isSearching)
                .onKeyPress(.downArrow) { select(selected + 1) }
                .onKeyPress(.upArrow) { select(selected - 1) }
                .onKeyPress(.escape) { leave(); return .handled }
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard !text.isEmpty || showsDownloads, tracks.indices.contains(selected) else { return .ignored }
                    let track = tracks[selected]
                    if press.modifiers.contains(.command) {
                        queueAlbum(of: track)
                    } else if press.modifiers.contains(.option) {
                        playNext(track)
                    } else {
                        queue(track)
                    }
                    return .handled
                }
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .font(.title3)
        .padding(12)
    }

    @ViewBuilder private var results: some View {
        if let problem {
            ContentUnavailableView("Search failed", systemImage: "exclamationmark.triangle", description: Text(problem))
        } else if tracks.isEmpty, model.reachability.isOffline, model.downloads.count == 0 {
            NothingDownloadedView()
        } else if tracks.isEmpty {
            ContentUnavailableView.search(text: text)
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            Button { selected = index; queue(track) } label: {
                                TrackRow(track: track, coverSize: 32)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(index == selected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .disabled(!track.isPlayable)
                            .contextMenu {
                                Button("Queue") { queue(track) }
                                Button("Play next") { playNext(track) }
                                Button("Queue the album") { queueAlbum(of: track) }
                                Divider()
                                DownloadButtons(track: track)
                            }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selected) {
                    if tracks.indices.contains(selected) { scroll.scrollTo(tracks[selected].id) }
                }
            }
        }
    }

    /// Offline there's little enough to list, but the queue comes first.
    private var showsDownloads: Bool { model.reachability.isOffline && player.queue.isEmpty && !tracks.isEmpty }

    private var footer: some View {
        HStack {
            if let queued {
                Text(queued).lineLimit(1)
            } else if model.reachability.isOffline, model.installed != nil {
                Label("No internet - only what's downloaded", systemImage: "wifi.slash")
            } else if !text.isEmpty {
                Text("↩ queue   ⌥↩ play next   ⌘↩ album")
            } else if model.installed != nil {
                Text(player.isRandom ? "⌘R stop random play" : "⌘R random play")
            }
            Spacer()
            Menu("More", systemImage: "gearshape") {
                if model.source.kind == .demo { Link("Play your own music…", destination: Source.guideAddress) }
                Button("Cover Roulette", action: openRoulette).disabled(model.installed == nil)
                Button("Settings…", action: openSettings)
                Button("Quit Segue") { NSApp.terminate(nil) }
            }
            .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Out of the search first, and then altogether.
    private func leave() {
        if text.isEmpty { close() } else { text = "" }
    }

    private func select(_ index: Int) -> KeyPress.Result {
        guard !tracks.isEmpty else { return .ignored }
        selected = min(max(index, 0), tracks.count - 1)
        return .handled
    }

    private func queue(_ track: Track) {
        guard track.isPlayable else { return }
        player.add([track])
        queued = "Queued \(track.title)"
    }

    private func playNext(_ track: Track) {
        guard track.isPlayable else { return }
        player.playNext(track)
        queued = "\(track.title) is next"
    }

    private func queueAlbum(of track: Track) {
        do {
            player.add(try model.album(of: track))
            queued = "Queued \(track.album)"
        } catch {
            problem = error.localizedDescription
        }
    }

    private func find() async {
        // Long enough to skip the searches for half typed words.
        try? await Task.sleep(for: .milliseconds(150))
        if Task.isCancelled { return }
        do {
            let found = try await model.search(text, atLeast: leastQuality)
            if !Task.isCancelled { (tracks, problem) = (found, nil) }
        } catch {
            if !Task.isCancelled { (tracks, problem) = ([], error.localizedDescription) }
        }
        selected = 0
    }
}

private struct NowPlayingView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if let track = player.current?.track { CoverView(track: track).frame(width: 72, height: 72) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.track.title ?? (player.isWaiting ? "Fetching…" : "Nothing playing")).font(.headline).lineLimit(2)
                    if let track = player.current?.track {
                        Text(track.artist).lineLimit(1)
                        Text(track.album).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                buttons
            }
            if player.current != nil { PositionSlider(waveformHeight: 32).labelsHidden().controlSize(.small).font(.footnote) }
            if let problem = player.problem { Text(problem).font(.footnote).foregroundStyle(.red) }
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button("Back", systemImage: "backward.fill") { player.back() }
                .disabled(!player.canGoBack)
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
                .disabled(player.current == nil && player.queue.isEmpty)
            Button("Skip", systemImage: "forward.fill") { player.skip() }
                .disabled(player.current == nil && player.queue.isEmpty)
            Button("Random play", systemImage: "shuffle") { player.playRandom(!player.isRandom) }
                .keyboardShortcut("r")
                .foregroundStyle(player.isRandom ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .disabled(model.installed == nil)
                .help(player.isRandom ? "Stop playing at random" : "Play the whole collection at random")
                .accessibilityAddTraits(player.isRandom ? .isSelected : [])
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.title2)
    }
}

private struct QueueList: View {
    @Environment(Player.self) private var player

    var body: some View {
        if player.queue.isEmpty {
            ContentUnavailableView("Nothing queued", systemImage: "music.note.list",
                                   description: Text("Search for something, or press shuffle to play anything."))
        } else {
            List {
                ForEach(player.queue) { item in
                    TrackRow(track: item.track, coverSize: 32)
                        .contextMenu {
                            DownloadButtons(track: item.track)
                            Divider()
                            Button("Remove from the queue") {
                                if let index = player.queue.firstIndex(of: item) { player.remove(at: [index]) }
                            }
                        }
                }
                .onDelete { player.remove(at: $0) }
                .onMove { player.move(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}
