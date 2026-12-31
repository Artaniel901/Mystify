import SwiftUI

struct NowPlayingSheetView: View {
    @EnvironmentObject private var store: MystifyStore
    @Environment(\.dismiss) private var dismiss

    @State private var isDraggingSlider = false
    @State private var dragPositionMs: Double = 0
    @State private var activePanel: DetailPanel = .artwork

    private enum DetailPanel {
        case artwork
        case lyrics
        case queue
    }

    var body: some View {
        let track = store.snapshot.now_playing
        let accent = track?.accentColor ?? Color(red: 0.56, green: 0.42, blue: 0.98)
        let durationMs = max(1.0, Double(store.snapshot.duration_ms))
        let displayPos = isDraggingSlider ? dragPositionMs : Double(store.snapshot.position_ms)

        ZStack {
            LinearGradient(
                colors: [accent.opacity(0.55), Color(red: 0.06, green: 0.06, blue: 0.09), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close player")

                    Spacer()

                    VStack(spacing: 2) {
                        Text(store.snapshot.context_label.isEmpty ? "NOW PLAYING" : store.snapshot.context_label.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                        if !store.snapshot.format_label.isEmpty {
                            Text(store.snapshot.format_label)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }

                    Spacer()

                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 12)

                Group {
                    switch activePanel {
                    case .artwork:
                        if let track {
                            ArtworkView(imageSet: track.art, size: 310, cornerRadius: 20, targetWidth: 640)
                                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
                                .padding(.vertical, 8)
                        }
                    case .lyrics:
                        lyricsPanel
                    case .queue:
                        queuePanel
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let track {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(track.artist_names)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        Spacer()
                        let liked = store.likedMap[track.uri] ?? false
                        Button {
                            store.toggleLike(trackURI: track.uri)
                        } label: {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.title2)
                                .foregroundStyle(liked ? accent : .white.opacity(0.8))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(liked ? "Unlike track" : "Like track")
                    }
                    .padding(.horizontal, 24)
                }

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { min(durationMs, displayPos) },
                            set: { dragPositionMs = $0 }
                        ),
                        in: 0...durationMs,
                        onEditingChanged: { editing in
                            isDraggingSlider = editing
                            if !editing {
                                store.seek(ms: UInt64(max(0, dragPositionMs)))
                            }
                        }
                    )
                    .tint(.white)

                    HStack {
                        Text(MystifyFormat.duration(ms: UInt64(max(0, displayPos))))
                        Spacer()
                        Text(MystifyFormat.duration(ms: store.snapshot.duration_ms))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.68))
                }
                .padding(.horizontal, 24)

                HStack(spacing: 24) {
                    Button {
                        store.toggleShuffle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.title3)
                            .foregroundStyle(store.snapshot.shuffle ? accent : .white.opacity(0.75))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Toggle shuffle")

                    Button {
                        store.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title)
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Previous track")

                    Button {
                        store.togglePause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 68, height: 68)
                            if store.snapshot.audio_loading {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: store.snapshot.isActivelyPlaying ? "pause.fill" : "play.fill")
                                    .font(.title)
                                    .foregroundStyle(.black)
                            }
                        }
                    }
                    .accessibilityLabel(store.snapshot.isActivelyPlaying ? "Pause" : "Play")

                    Button {
                        store.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title)
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Next track")

                    Button {
                        store.cycleRepeat()
                    } label: {
                        let icon = store.snapshot.repeatMode == "track" ? "repeat.1" : "repeat"
                        let active = store.snapshot.repeatMode != "off"
                        Image(systemName: icon)
                            .font(.title3)
                            .foregroundStyle(active ? accent : .white.opacity(0.75))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Cycle repeat mode")
                }

                HStack(spacing: 36) {
                    panelButton(icon: "quote.bubble.fill", label: "Lyrics", panel: .lyrics)
                    panelButton(icon: "list.bullet", label: "Up Next", panel: .queue)
                }
                .padding(.bottom, 16)
            }
        }
        .onChange(of: activePanel) { panel in
            if panel == .lyrics {
                Task { await store.loadLyricsForCurrentTrack() }
            }
        }
    }

    private func panelButton(icon: String, label: String, panel: DetailPanel) -> some View {
        let isActive = activePanel == panel
        return Button {
            activePanel = isActive ? .artwork : panel
        } label: {
            Label(label, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isActive ? .black : .white.opacity(0.88))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(isActive ? Color.white : Color.white.opacity(0.14), in: Capsule())
        }
    }

    private var lyricsPanel: some View {
        Group {
            if store.isLoadingLyrics {
                ProgressView("Loading synced lyrics...")
                    .tint(.white)
            } else if let lyrics = store.currentLyrics, !lyrics.lines.isEmpty {
                let currentIdx = activeLyricIndex(lines: lyrics.lines, posMs: store.snapshot.position_ms)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { idx, line in
                                let isActive = idx == currentIdx
                                Button {
                                    if line.start_ms > 0 {
                                        store.seek(ms: line.start_ms)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(line.words)
                                            .font(isActive ? .title3.bold() : .body.weight(.medium))
                                            .foregroundStyle(isActive ? .white : .white.opacity(0.45))
                                            .multilineTextAlignment(.leading)
                                        if let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.6))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                    }
                    .onChange(of: currentIdx) { idx in
                        if let idx {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                }
            } else {
                Text("No lyrics available for this track.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }

    private var queuePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Up Next (\(store.snapshot.upcoming.count))")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if store.snapshot.queued_count > 0 {
                    Button("Clear Queue") {
                        store.clearQueue()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                }
            }
            .padding(.horizontal, 24)

            if store.snapshot.upcoming.isEmpty {
                Text("Queue is empty.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(store.snapshot.upcoming.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                store.playUpcoming(index: idx)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(imageSet: item.track.art, size: 44, cornerRadius: 8, targetWidth: 160)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.track.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(item.track.artist_names)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.65))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if item.source == "queue" {
                                        Text("QUEUED")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white.opacity(0.75))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.white.opacity(0.14), in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 24)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func activeLyricIndex(lines: [LyricLine], posMs: UInt64) -> Int? {
        var matched: Int?
        for (idx, line) in lines.enumerated() {
            if line.start_ms <= posMs {
                matched = idx
            } else {
                break
            }
        }
        return matched
    }
}
