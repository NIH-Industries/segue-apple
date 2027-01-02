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
    @State private var showingRoulette = false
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
            model.reachability.check()
            model.downloads.resume()
            model.scrobbler.send()
            Task { await model.update() }
        }
        .task(id: "\(model.searchable) \(leastQuality) \(text)") { await find() }
        #if DEBUG
        .onAppear {
            let environment = ProcessInfo.processInfo.environment
            text = environment["SEGUE_SEARCH"] ?? text
            searchingSideways = environment["SEGUE_SEARCH"] != nil
            showingQueue = environment["SEGUE_SHOW_QUEUE"] != nil && !isWide
            showingSettings = environment["SEGUE_SHOW_SETTINGS"] != nil
            showingRoulette = environment["SEGUE_SHOW_ROULETTE"] != nil
            if environment["SEGUE_SIDEWAYS"] != nil {
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            if let link = environment["SEGUE_LINK"].flatMap(URL.init) { offer(link) }
        }
        #endif
        .onOpenURL { offer($0) }
        .asksAboutOfferedSource()
        .sheet(isPresented: $showingQueue) { QueueView() }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .fullScreenCover(isPresented: $showingRoulette) { RouletteScreen() }
    }

    private var search: some View {
        NavigationStack {
            List {
                if model.reachability.isOffline, model.installed != nil {
                    Label("No internet - showing what's downloaded", systemImage: "wifi.slash")
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).listRowSeparator(.hidden)
                }
                ForEach(tracks) { track in
                    Button { player.add([track]) } label: { TrackRow(track: track) }
                        .disabled(!track.isPlayable)
                        .swipeActions(edge: .leading) {
                            Button("Next") { player.playNext(track) }.tint(.indigo)
                        }
                        .contextMenu {
                            Button("Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { player.add([track]) }
                                .disabled(!track.isPlayable)
                            Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(track) }
                            Button("Queue the album", systemImage: "square.stack") { queueAlbum(of: track) }
                            Divider()
                            DownloadButtons(track: track)
                        }
                }
            }
            .listStyle(.plain)
            .overlay {
                if let problem {
                    ContentUnavailableView("Search failed", systemImage: "exclamationmark.triangle", description: Text(problem))
                } else if model.installed == nil {
                    NoLibraryView { showingSettings = true }
                } else if tracks.isEmpty {
                    if model.reachability.isOffline, model.downloads.count == 0 {
                        NothingDownloadedView()
                    } else if text.isEmpty {
                        ContentUnavailableView {
                            Label("Search for something", systemImage: "music.note")
                        } description: {
                            Text("Tap a track to queue it, or hold it for the album and to download.")
                        } actions: {
                            if !player.isRandom {
                                Button("Play anything", systemImage: "shuffle") { player.playRandom(true) }
                                    .buttonStyle(.borderedProminent)
                            }
                            if model.source.kind == .demo { Button("Play your own music") { showingSettings = true } }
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
                if model.installed != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cover Roulette", systemImage: "square.grid.3x3.fill") { showingRoulette = true }
                    }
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

    /// Nothing can be asked from behind a sheet, so they're put away first.
    private func offer(_ link: URL) {
        guard let source = Source(link: link) else { return }
        let isCovered = showingQueue || showingSettings || showingRoulette
        (showingQueue, showingSettings, showingRoulette) = (false, false, false)
        Task {
            if isCovered { try? await Task.sleep(for: .milliseconds(700)) }
            model.offered = source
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
    }

    private func queueAlbum(of track: Track) {
        do { player.add(try model.album(of: track)) } catch { problem = error.localizedDescription }
    }
}
