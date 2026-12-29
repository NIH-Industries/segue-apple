import MediaPlayer
import SegueKit

/// The lock screen, control centre and headphone buttons, and a Mac's media keys.
@MainActor
final class RemoteControls {
    private let player: Player

    private let covers: Covers
    private var showing: Track?

    init(player: Player, covers: Covers) {
        self.player = player
        self.covers = covers
        let center = MPRemoteCommandCenter.shared()
        on(center.playCommand) { $0.play() }
        on(center.pauseCommand) { $0.pause() }
        on(center.togglePlayPauseCommand) { $0.toggle() }
        on(center.nextTrackCommand) { $0.skip() }
        on(center.previousTrackCommand) { $0.back() }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in player?.seek(to: time) }
            return .success
        }
        player.onChange = { [weak self] in self?.update() }
    }

    private func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
        command.addTarget { [weak player] _ in
            Task { @MainActor in if let player { action(player) } }
            return .success
        }
    }

    private func update() {
        let center = MPNowPlayingInfoCenter.default()
        #if os(macOS)
        // A phone goes by the audio, but a Mac has to be told.
        center.playbackState = player.isPlaying ? .playing : player.current == nil ? .stopped : .paused
        #endif
        guard let track = player.current?.track else {
            // Kept while the next track is on its way, so the controls stay put.
            if !player.isWaiting { center.nowPlayingInfo = nil }
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        if track != showing {
            showing = track
            artwork = nil
            Task {
                let image = await covers.image(for: track)
                guard showing == track, let image else { return }
                artwork = Self.artwork(image)
                update()
            }
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
    }

    private var artwork: MPMediaItemArtwork?

    /// Not on the main actor, since the system asks for the image on a thread of its own.
    private nonisolated static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
