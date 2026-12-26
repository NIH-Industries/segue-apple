import MediaPlayer
import SegueKit

/// The lock screen, control centre and headphone buttons.
@MainActor
final class RemoteControls {
    private let player: Player

    init(player: Player) {
        self.player = player
        let center = MPRemoteCommandCenter.shared()
        on(center.playCommand) { $0.play() }
        on(center.pauseCommand) { $0.pause() }
        on(center.togglePlayPauseCommand) { $0.toggle() }
        on(center.nextTrackCommand) { $0.skip() }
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
        guard let track = player.current?.track else {
            // Kept while the next track is on its way, so the controls stay put.
            if !player.isWaiting { center.nowPlayingInfo = nil }
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
    }
}
