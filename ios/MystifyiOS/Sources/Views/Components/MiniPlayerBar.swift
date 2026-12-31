import SwiftUI

struct MiniPlayerBar: View {
    @EnvironmentObject private var store: MystifyStore
    let onTapOpen: () -> Void

    var body: some View {
        if let track = store.snapshot.now_playing {
            let progress: Double = {
                guard store.snapshot.duration_ms > 0 else { return 0 }
                return min(1.0, max(0.0, Double(store.snapshot.position_ms) / Double(store.snapshot.duration_ms)))
            }()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ArtworkView(imageSet: track.art, size: 42, cornerRadius: 8, targetWidth: 160)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist_names)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if store.snapshot.audio_loading {
                        ProgressView()
                            .tint(.white)
                            .frame(width: 44, height: 44)
                    } else {
                        Button {
                            store.togglePause()
                        } label: {
                            Image(systemName: store.snapshot.isActivelyPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(store.snapshot.isActivelyPlaying ? "Pause" : "Play")
                    }

                    Button {
                        store.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 40, height: 44)
                    }
                    .accessibilityLabel("Next track")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapOpen)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.14))
                        Rectangle()
                            .fill(track.accentColor)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 2.5)
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .padding(.horizontal, 10)
        }
    }
}
