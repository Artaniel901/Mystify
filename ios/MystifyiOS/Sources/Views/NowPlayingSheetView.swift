import SwiftUI

struct NowPlayingSheetView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    let onOpenConnect: () -> Void

    @State private var isDraggingSlider = false
    @State private var dragPositionMs: Double = 0
    @State private var activePanel: DetailPanel = .artwork

    private enum DetailPanel {
        case artwork
        case lyrics
        case queue
    }

    private var accent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    private var isRemote: Bool {
        store.isControllingRemote
    }

    private var displayTitle: String {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.title.isEmpty ? "Playing remotely" : rem.title
        }
        return store.snapshot.now_playing?.title ?? ""
    }

    private var displayArtist: String {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.artist
        }
        return store.snapshot.now_playing?.artist_names ?? ""
    }

    private var displayTrackURI: String {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.track_uri
        }
        return store.snapshot.now_playing?.uri ?? ""
    }

    private var displayDurationMs: UInt64 {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.duration_ms
        }
        return store.snapshot.duration_ms
    }

    private var displayPositionMs: UInt64 {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.estimatedPositionMs
        }
        return store.snapshot.position_ms
    }

    private var isActivelyPlaying: Bool {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.is_playing
        }
        return store.snapshot.isActivelyPlaying
    }

    private var isShuffleOn: Bool {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.shuffle
        }
        return store.snapshot.shuffle
    }

    private var repeatModeStr: String {
        if isRemote, let rem = store.connect.remote_playback {
            return rem.repeatMode
        }
        return store.snapshot.repeatMode
    }

    var body: some View {
        let durationMs = max(1.0, Double(displayDurationMs))
        let displayPos = isDraggingSlider ? dragPositionMs : Double(displayPositionMs)

        ZStack {
            MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor ?? accent)

            VStack(spacing: 14) {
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

                    VStack(spacing: 3) {
                        Text(
                            isRemote
                                ? "PLAYING ON \(store.connect.remote_playback?.active_device_name.uppercased() ?? "REMOTE")"
                                : (store.snapshot.context_label.isEmpty ? "NOW PLAYING" : store.snapshot.context_label.uppercased())
                        )
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isRemote ? accent : .white.opacity(0.72))
                        .lineLimit(1)

                        HStack(spacing: 6) {
                            if !isRemote && !store.snapshot.format_label.isEmpty {
                                Text(store.snapshot.format_label)
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            if store.jam.active {
                                Label("Jam (\(store.jam.member_count))", systemImage: "person.2.wave.2.fill")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(accent, in: Capsule())
                            }
                        }
                    }

                    Spacer()

                    Menu {
                        Section("Sleep Timer") {
                            ForEach(SleepTimerOption.allCases) { opt in
                                Button {
                                    store.setSleepTimer(opt)
                                } label: {
                                    HStack {
                                        Text(opt.label)
                                        if store.sleepTimer == opt {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                        if !isRemote && store.snapshot.ab_repeat_available {
                            Section("A-B Loop Repeat") {
                                Button("Set A Point (Start)") {
                                    store.triggerAbRepeat("set_start")
                                }
                                Button("Set B Point (End)") {
                                    store.triggerAbRepeat("set_end")
                                }
                                if store.snapshot.ab_repeat_mode != "off" {
                                    Button("Clear A-B Loop", role: .destructive) {
                                        store.triggerAbRepeat("clear")
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: store.sleepTimer == .off ? "ellipsis.circle" : "moon.zzz.fill")
                            .font(.title3)
                            .foregroundStyle(store.sleepTimer == .off ? .white : accent)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Playback tools: Sleep Timer and A-B Repeat")
                }
                .padding(.horizontal, 12)

                if isRemote {
                    Button {
                        store.transferToThisPhone()
                    } label: {
                        Label("Switch Playback to \(store.deviceName)", systemImage: "iphone.and.arrow.forward")
                            .font(.caption.bold())
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if !isRemote && store.snapshot.ab_repeat_mode != "off" {
                    HStack(spacing: 10) {
                        Image(systemName: "repeat.circle.fill")
                            .foregroundStyle(accent)
                        if store.snapshot.ab_repeat_mode == "start" {
                            Text("Loop A: \(MystifyFormat.duration(ms: store.snapshot.ab_start_ms)) → tap Set B")
                                .font(.caption.monospacedDigit())
                            Button("Set B") { store.triggerAbRepeat("set_end") }
                                .font(.caption.bold())
                                .foregroundStyle(accent)
                        } else {
                            Text("Loop A–B: \(MystifyFormat.duration(ms: store.snapshot.ab_start_ms)) – \(MystifyFormat.duration(ms: store.snapshot.ab_end_ms))")
                                .font(.caption.monospacedDigit())
                        }
                        Button("Clear") { store.triggerAbRepeat("clear") }
                            .font(.caption.bold())
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .mystifyGlassCard(cornerRadius: 12)
                }

                Group {
                    switch activePanel {
                    case .artwork:
                        if isRemote, let rem = store.connect.remote_playback, let url = URL(string: rem.image_url) {
                            AsyncImage(url: url) { img in
                                img.resizable().scaledToFill()
                            } placeholder: {
                                Color(white: 0.16)
                            }
                            .frame(width: 296, height: 296)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
                        } else if let track = store.snapshot.now_playing {
                            ArtworkView(imageSet: track.art, size: 296, cornerRadius: 22, targetWidth: 640)
                                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
                        }
                    case .lyrics:
                        lyricsPanel
                    case .queue:
                        queuePanel
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayTitle)
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(displayArtist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                    Spacer()
                    if !displayTrackURI.isEmpty {
                        let liked = store.likedMap[displayTrackURI] ?? false
                        Button {
                            store.toggleLike(trackURI: displayTrackURI)
                        } label: {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.title2)
                                .foregroundStyle(liked ? accent : .white.opacity(0.8))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(liked ? "Unlike track" : "Like track")
                    }
                }
                .padding(.horizontal, 24)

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
                    .tint(accent)

                    HStack {
                        Text(MystifyFormat.duration(ms: UInt64(max(0, displayPos))))
                        Spacer()
                        if store.sleepSecondsRemaining > 0 {
                            Label(MystifyFormat.duration(ms: UInt64(store.sleepSecondsRemaining * 1000)), systemImage: "moon.zzz.fill")
                                .foregroundStyle(accent)
                            Spacer()
                        }
                        Text(MystifyFormat.duration(ms: displayDurationMs))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.68))
                }
                .padding(.horizontal, 24)

                HStack(spacing: 22) {
                    Button {
                        store.toggleShuffle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.title3)
                            .foregroundStyle(isShuffleOn ? accent : .white.opacity(0.75))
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
                            if !isRemote && store.snapshot.audio_loading {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: isActivelyPlaying ? "pause.fill" : "play.fill")
                                    .font(.title)
                                    .foregroundStyle(.black)
                            }
                        }
                    }
                    .accessibilityLabel(isActivelyPlaying ? "Pause" : "Play")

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
                        let icon = repeatModeStr == "track" ? "repeat.1" : "repeat"
                        let active = repeatModeStr != "off"
                        Image(systemName: icon)
                            .font(.title3)
                            .foregroundStyle(active ? accent : .white.opacity(0.75))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Cycle repeat mode")
                }

                HStack(spacing: 12) {
                    Button(action: onOpenConnect) {
                        Label(
                            store.jam.active ? "Jam" : (isRemote ? "Devices" : "Connect"),
                            systemImage: store.jam.active ? "person.2.wave.2.fill" : "hifispeaker.2.fill"
                        )
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle((isRemote || store.jam.active) ? .black : .white.opacity(0.9))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background((isRemote || store.jam.active) ? accent : Color.white.opacity(0.14), in: Capsule())
                    }

                    panelButton(icon: "quote.bubble.fill", label: "Lyrics", panel: .lyrics)
                    panelButton(icon: "list.bullet", label: "Queue", panel: .queue)
                }
                .padding(.bottom, 14)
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
                .foregroundStyle(isActive ? .black : .white.opacity(0.9))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(isActive ? Color.white : Color.white.opacity(0.14), in: Capsule())
        }
    }

    private var lyricsPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("Timing offset: \(store.lyricOffsetMs >= 0 ? "+" : "")\(store.lyricOffsetMs) ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Button("-250ms") { store.adjustLyricOffset(deltaMs: -250) }
                    .font(.caption2.bold())
                Button("0") { store.adjustLyricOffset(deltaMs: -store.lyricOffsetMs) }
                    .font(.caption2.bold())
                Button("+250ms") { store.adjustLyricOffset(deltaMs: 250) }
                    .font(.caption2.bold())
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 24)

            if store.isLoadingLyrics {
                ProgressView("Loading synced lyrics...")
                    .tint(accent)
                    .frame(maxHeight: .infinity)
            } else if let lyrics = store.currentLyrics, !lyrics.lines.isEmpty {
                let effectivePos = UInt64(max(0, Int64(displayPositionMs) + Int64(store.lyricOffsetMs)))
                let currentIdx = activeLyricIndex(lines: lyrics.lines, posMs: effectivePos)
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
                                            .foregroundStyle(isActive ? .white : .white.opacity(0.42))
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
                        .padding(.vertical, 10)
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
                    .frame(maxHeight: .infinity)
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
                    .foregroundStyle(accent)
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
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(accent, in: Capsule())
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
