import SwiftUI

struct TrackRowView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    let track: Track
    let index: Int?
    var showArtwork: Bool = true
    let onPlay: () -> Void

    private var accent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    private var isCurrent: Bool {
        if store.isControllingRemote {
            return store.connect.remote_playback?.track_uri == track.uri
        }
        return store.snapshot.now_playing?.uri == track.uri
    }

    private var isLiked: Bool {
        store.likedMap[track.uri] ?? false
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                if showArtwork {
                    ArtworkView(imageSet: track.art, size: 48, cornerRadius: 8, targetWidth: 160)
                } else if let idx = index {
                    Text("\(idx + 1)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(isCurrent ? accent : .secondary)
                        .frame(width: 26, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if isCurrent {
                            Image(systemName: store.snapshot.isActivelyPlaying ? "waveform" : "pause.fill")
                                .font(.caption)
                                .foregroundStyle(accent)
                        }
                        Text(track.title)
                            .font(.body.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? accent : .primary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        if track.explicit {
                            Text("E")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                        }
                        Text(track.artist_names)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Text(track.formattedDuration)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Menu {
                    Button {
                        store.playNext(track)
                    } label: {
                        Label("Play Next", systemImage: "text.insert")
                    }
                    Button {
                        store.addToQueue(track)
                    } label: {
                        Label("Add to Queue", systemImage: "text.badge.plus")
                    }
                    Button {
                        store.toggleLike(trackURI: track.uri)
                    } label: {
                        Label(
                            isLiked ? "Remove from Liked Songs" : "Save to Liked Songs",
                            systemImage: isLiked ? "heart.slash" : "heart"
                        )
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 44)
                }
                .accessibilityLabel("More options for \(track.title)")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(track.playable ? 1.0 : 0.45)
        .disabled(!track.playable)
    }
}
