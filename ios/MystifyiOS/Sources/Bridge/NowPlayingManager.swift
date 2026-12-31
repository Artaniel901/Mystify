import Foundation
import MediaPlayer
import UIKit

@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    private var lastArtworkURL: URL?
    private var cachedArtwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var commandsRegistered = false

    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((UInt64) -> Void)?

    private init() {}

    func registerRemoteCommands() {
        guard !commandsRegistered else { return }
        commandsRegistered = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPlay?() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPause?() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onTogglePause?() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onNext?() }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPrevious?() }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let ms = UInt64(max(0, posEvent.positionTime * 1000.0))
            Task { @MainActor in self?.onSeek?(ms) }
            return .success
        }
    }

    func update(snapshot: PlayerSnapshot) {
        guard let track = snapshot.now_playing else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist_names,
            MPMediaItemPropertyPlaybackDuration: Double(snapshot.duration_ms) / 1000.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(snapshot.position_ms) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: snapshot.isActivelyPlaying ? 1.0 : 0.0
        ]
        if let albumName = track.album?.name, !albumName.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = albumName
        }
        if let art = cachedArtwork {
            info[MPMediaItemPropertyArtwork] = art
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if let url = track.art.pickURL(targetWidth: 640), url != lastArtworkURL {
            lastArtworkURL = url
            artworkTask?.cancel()
            artworkTask = Task { [weak self] in
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let image = UIImage(data: data),
                      !Task.isCancelled else {
                    return
                }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                await MainActor.run {
                    guard let self, self.lastArtworkURL == url else { return }
                    self.cachedArtwork = artwork
                    var current = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    current[MPMediaItemPropertyArtwork] = artwork
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = current
                }
            }
        }
    }
}
