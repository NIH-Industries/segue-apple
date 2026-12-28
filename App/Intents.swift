import AppIntents
import SegueKit

/// What Siri and the Shortcuts app can ask for. None of them open the app, so
/// they work from a locked phone, and may be what launches it.
struct PlayRandomIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play at Random"
    static let description = IntentDescription("Plays the whole collection at random.")

    @MainActor
    func perform() async throws -> some IntentResult {
        let player = try readyPlayer()
        player.playRandom(true)
        // It may have been playing at random already, and been paused.
        player.play()
        try await started(player)
        return .result()
    }
}

struct PlayIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play"
    static let description = IntentDescription("Carries on with what was playing, or plays at random if nothing was.")

    @MainActor
    func perform() async throws -> some IntentResult {
        let player = try readyPlayer()
        if player.current == nil, player.queue.isEmpty { player.playRandom(true) }
        player.play()
        try await started(player)
        return .result()
    }
}

struct PauseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Pause"
    static let description = IntentDescription("Pauses what is playing.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try Model.shared.get().player.pause()
        return .result()
    }
}

struct SkipIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Skip"
    static let description = IntentDescription("Goes on to the next track.")

    @MainActor
    func perform() async throws -> some IntentResult {
        let player = try readyPlayer()
        guard player.current != nil || !player.queue.isEmpty else { throw IntentProblem.nothingPlaying }
        player.skip()
        return .result()
    }
}

struct SegueShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayRandomIntent(), phrases: [
            "Shuffle \(.applicationName)",
            "Play anything on \(.applicationName)",
            "Play random tracks on \(.applicationName)",
            "Play \(.applicationName) at random",
        ], shortTitle: "Play at Random", systemImageName: "shuffle")
        AppShortcut(intent: PlayIntent(), phrases: [
            "Play \(.applicationName)",
            "Resume \(.applicationName)",
        ], shortTitle: "Play", systemImageName: "play.fill")
        AppShortcut(intent: PauseIntent(), phrases: [
            "Pause \(.applicationName)",
            "Stop \(.applicationName)",
        ], shortTitle: "Pause", systemImageName: "pause.fill")
        AppShortcut(intent: SkipIntent(), phrases: [
            "Skip on \(.applicationName)",
            "Skip this track on \(.applicationName)",
            "Next track on \(.applicationName)",
        ], shortTitle: "Skip", systemImageName: "forward.fill")
    }
}

private enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case noLibrary, nothingPlaying, player(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noLibrary: "There's no library yet. Open the app to fetch it."
        case .nothingPlaying: "Nothing is playing."
        case .player(let problem): "\(problem)"
        }
    }
}

@MainActor
private func readyPlayer() throws -> Player {
    let model = try Model.shared.get()
    guard model.installed != nil else { throw IntentProblem.noLibrary }
    // An old problem shouldn't be taken for a new one.
    if model.player.problem != nil { model.player.retry() }
    return model.player
}

/// Waits a while for the first track to be fetched, so a refusal can be told.
/// One track that won't play isn't one, as the next has its turn.
/// The engine is running by then, which keeps the app going in the background.
@MainActor
private func started(_ player: Player) async throws {
    for _ in 0..<40 where player.isWaiting {
        try await Task.sleep(for: .seconds(0.25))
    }
    if player.current == nil, let problem = player.problem { throw IntentProblem.player(problem) }
    if !player.isPlaying { throw IntentProblem.player("Couldn't start playing.") }
}
