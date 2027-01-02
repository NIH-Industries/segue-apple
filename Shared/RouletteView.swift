import SegueKit
import SwiftUI

/// Covers from edge to edge, one changing for another every so often. Choosing one queues its album.
struct RouletteView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    /// Nothing changes while there's nobody to see it.
    let isSeen: @MainActor () -> Bool
    @State private var wall = CoverWall()
    @State private var hasLooked = false
    /// Left alone: under the pointer or a finger, or just queued.
    @State private var hovered: Int?
    @State private var pressed: Int?
    @State private var queued: [Int: String] = [:]
    @State private var problem: String?

    #if os(macOS)
    private let side = 170.0
    #else
    private let side = UIDevice.current.userInterfaceIdiom == .pad ? 170.0 : 125.0
    #endif

    var body: some View {
        GeometryReader { space in
            let grid = CoverWall.Grid(width: space.size.width, height: space.size.height, side: side)
            VStack(spacing: 0) {
                ForEach(0..<grid.rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<grid.columns, id: \.self) { column in
                            square(row * grid.columns + column).frame(width: grid.side, height: grid.side)
                        }
                    }
                }
            }
            .frame(width: space.size.width, height: space.size.height)
            .clipped()
            .onChange(of: grid) { wall.fill(grid) }
            .task(id: model.searchable) {
                // Kept to what can be played, when there's no signal.
                var new = CoverWall(albums: await model.albumsWithCovers())
                if Task.isCancelled { return }
                new.fill(grid)
                (wall, queued, hasLooked) = (new, [:], true)
            }
        }
        .background(.black)
        .overlay {
            if hasLooked, wall.isEmpty {
                ContentUnavailableView("No covers", systemImage: "square.grid.3x3",
                                       description: Text(model.reachability.isOffline
                                           ? "None of the albums you've downloaded has one."
                                           : "Nothing in this collection has one yet."))
                    .environment(\.colorScheme, .dark)
            }
        }
        .overlay(alignment: .bottom) {
            if let problem { Text(problem).font(.footnote).padding(8).background(.regularMaterial, in: .capsule).padding() }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled, isSeen() { wall.swap(except: Set([hovered, pressed].compactMap { $0 }).union(queued.keys)) }
            }
        }
    }

    @ViewBuilder private func square(_ index: Int) -> some View {
        if wall.squares.indices.contains(index) {
            RouletteSquare(track: wall.squares[index], queued: queued[index],
                           press: { pressed = $0 ? index : (pressed == index ? nil : pressed) },
                           choose: { queue($0, from: index) })
                .onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
        } else {
            Color.black
        }
    }

    private func queue(_ track: Track, from index: Int) {
        // Twice would be by accident.
        guard queued[index] == nil else { return }
        do {
            player.add(try model.albumWithCover(of: track))
            (queued[index], problem) = (track.album.isEmpty ? track.title : track.album, nil)
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                queued[index] = nil
            }
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct RouletteSquare: View {
    @Environment(Model.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What it's to show, once its cover is ready.
    let track: Track
    let queued: String?
    let press: (Bool) -> Void
    let choose: (Track) -> Void
    @State private var shown: Track?
    @State private var image: PlatformImage?
    @State private var angle = 0.0
    @State private var opacity = 1.0
    /// What was there as it was pressed, in case it changes before it's let go.
    @State private var held: Track?

    var body: some View {
        Button {
            if let chosen = held ?? shown { choose(chosen) }
            held = nil
        } label: {
            Color.black
                .overlay {
                    if let image {
                        #if os(macOS)
                        Image(nsImage: image).resizable().scaledToFill()
                        #else
                        Image(uiImage: image).resizable().scaledToFill()
                        #endif
                    }
                }
                .clipped()
                .opacity(opacity)
                .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
                .overlay { if let queued { mark(queued) } }
                .contentShape(.rect)
        }
        .buttonStyle(Pressing { isPressed in
            if isPressed { held = shown }
            press(isPressed)
        })
        .accessibilityLabel(shown.map { "\($0.album), \($0.artist)" } ?? "")
        .accessibilityHint("Queues the album")
        #if os(macOS)
        .help(shown.map { "\($0.album) - \($0.artist)" } ?? "")
        #endif
        .task(id: track) { await change() }
    }

    private func mark(_ name: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle)
            Text(name).font(.caption.bold()).multilineTextAlignment(.center).lineLimit(3)
        }
        .foregroundStyle(.white)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.65))
        .transition(.opacity)
    }

    private func change() async {
        guard track != shown else { return }
        // Fetched first, or it would turn over to nothing.
        let next = await model.covers.image(for: track)
        if Task.isCancelled { return }
        guard shown != nil else { (shown, image) = (track, next); return }
        withAnimation(.easeIn(duration: 0.3)) { if reduceMotion { opacity = 0 } else { angle = 90 } }
        try? await Task.sleep(for: .seconds(0.3))
        // Carried through even if it's to change again, so it's never left edge on.
        (shown, image) = (track, next)
        if !reduceMotion { angle = -90 }
        withAnimation(.easeOut(duration: 0.3)) { (angle, opacity) = (0, 1) }
    }
}

/// Looks no different, but says when it's pressed and let go.
private struct Pressing: ButtonStyle {
    let changed: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.2 : 0)
            .onChange(of: configuration.isPressed) { changed(configuration.isPressed) }
    }
}
