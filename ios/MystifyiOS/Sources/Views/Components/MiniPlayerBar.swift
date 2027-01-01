import SwiftUI

struct MiniPlayerBar: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    let onTapOpen: () -> Void
    let onTapDevices: () -> Void

    private var hasActivePlayback: Bool {
        store.snapshot.now_playing != nil || store.isControllingRemote
    }

    private var titleText: String {
        if store.isControllingRemote, let rem = store.connect.remote_playback {
            return rem.title.isEmpty ? "Playing remotely" : rem.title
        }
        return store.snapshot.now_playing?.title ?? ""
    }

    private var artistText: String {
        if store.isControllingRemote, let rem = store.connect.remote_playback {
            return rem.artist
        }
        return store.snapshot.now_playing?.artist_names ?? ""
    }

    private var isPlaying: Bool {
        if store.isControllingRemote, let rem = store.connect.remote_playback {
            return rem.is_playing
        }
        return store.snapshot.isActivelyPlaying
    }

    private var progress: Double {
        if store.isControllingRemote, let rem = store.connect.remote_playback, rem.duration_ms > 0 {
            return min(1.0, max(0.0, Double(rem.estimatedPositionMs) / Double(rem.duration_ms)))
        }
        guard store.snapshot.duration_ms > 0 else { return 0 }
        return min(1.0, max(0.0, Double(store.snapshot.position_ms) / Double(store.snapshot.duration_ms)))
    }

    private var activeAccent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    var body: some View {
        if hasActivePlayback {
            VStack(spacing: 0) {
                if store.isControllingRemote, let rem = store.connect.remote_playback {
                    Button(action: onTapDevices) {
                        HStack(spacing: 6) {
                            Image(systemName: store.jam.active ? "person.2.wave.2.fill" : "hifispeaker.2.fill")
                                .font(.caption2)
                            Text(store.jam.active ? "Jam • \(rem.active_device_name)" : "Playing on \(rem.active_device_name)")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("Switch")
                                .font(.caption2.bold())
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(activeAccent)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 11) {
                    if store.isControllingRemote, let rem = store.connect.remote_playback, let url = URL(string: rem.image_url) {
                        AsyncImage(url: url) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            Color(white: 0.16)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else if let track = store.snapshot.now_playing {
                        ArtworkView(imageSet: track.art, size: 44, cornerRadius: 8, targetWidth: 160)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if store.jam.active {
                                Image(systemName: "person.2.wave.2.fill")
                                    .font(.caption2)
                                    .foregroundStyle(activeAccent)
                            }
                            Text(artistText)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    Button(action: onTapDevices) {
                        Image(systemName: store.jam.active ? "person.2.wave.2.fill" : "hifispeaker.2.fill")
                            .font(.subheadline)
                            .foregroundStyle((store.connect.connected || store.jam.active) ? activeAccent : .white.opacity(0.75))
                            .frame(width: 36, height: 44)
                    }
                    .accessibilityLabel("Connect devices and Jam")

                    if !store.isControllingRemote && store.snapshot.audio_loading {
                        ProgressView()
                            .tint(.white)
                            .frame(width: 40, height: 44)
                    } else {
                        Button {
                            store.togglePause()
                        } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 44)
                        }
                        .accessibilityLabel(isPlaying ? "Pause" : "Play")
                    }

                    Button {
                        store.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 34, height: 44)
                    }
                    .accessibilityLabel("Next track")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapOpen)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.14))
                        Rectangle()
                            .fill(activeAccent)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 2.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .mystifyGlassCard(cornerRadius: 18)
            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
            .padding(.horizontal, 10)
        }
    }
}
