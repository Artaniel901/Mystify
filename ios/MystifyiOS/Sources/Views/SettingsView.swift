import AVFoundation
import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    let onOpenConnect: () -> Void

    enum SettingsCategory: String, CaseIterable, Identifiable {
        case all = "All"
        case general = "General"
        case appearance = "Appearance"
        case audio = "Audio & DSP"
        case playback = "Playback"
        case storage = "Storage"
        case network = "Network"

        var id: String { rawValue }
    }

    @State private var selectedCategory: SettingsCategory = .all
    @State private var deviceNameDraft = ""
    @State private var proxyPortText = "8080"

    private let sideStoreSourceURL = "https://github.com/Artaniel901/Mystify/releases/download/ios-latest/altstore-source.json"

    private var accent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    private func show(_ cat: SettingsCategory) -> Bool {
        selectedCategory == .all || selectedCategory == cat
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroHeaderCard

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SettingsCategory.allCases) { cat in
                            let active = selectedCategory == cat
                            Button {
                                selectedCategory = cat
                            } label: {
                                Text(cat.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(active ? .black : .white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(active ? accent : Color.white.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if show(.general) {
                    generalSection
                }
                if show(.appearance) {
                    appearanceSection
                }
                if show(.audio) {
                    audioSection
                }
                if show(.playback) {
                    playbackSection
                }
                if show(.storage) {
                    storageSection
                }
                if show(.network) {
                    networkSection
                }

                aboutAndUpdatesSection
                Spacer(minLength: 100)
            }
            .padding(16)
        }
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle("Settings")
        .onAppear {
            deviceNameDraft = store.deviceName
            proxyPortText = String(store.proxySettings.port)
            Task { await store.refreshCacheStats() }
        }
    }

    private var heroHeaderCard: some View {
        HStack(spacing: 14) {
            Image("MystifyLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(accent.opacity(0.5), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(store.username ?? "Spotify Listener")
                    .font(.headline)
                    .foregroundStyle(.white)
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.connect.connected ? accent : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(store.connect.connected ? "Spotify Connect Ready" : store.connect.status)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            Spacer()

            Button(action: onOpenConnect) {
                Label(store.jam.active ? "Jam" : "Devices", systemImage: store.jam.active ? "person.2.wave.2.fill" : "hifispeaker.2.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .mystifyGlassCard(cornerRadius: 20)
    }

    private var generalSection: some View {
        settingsCard(title: "General & Account", icon: "person.crop.circle.fill") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Spotify Connect Device Name")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("iPhone name", text: $deviceNameDraft)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        Button("Save") {
                            store.updateDeviceName(deviceNameDraft)
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                    }
                }

                Divider().overlay(Color.white.opacity(0.1))

                Button(role: .destructive) {
                    Task { await store.logout() }
                } label: {
                    Label("Sign Out of Spotify", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var appearanceSection: some View {
        settingsCard(title: "Appearance & Liquid Glass", icon: "paintbrush.fill") {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Liquid Glass Layout", isOn: $theme.liquidGlassEnabled)
                    .tint(accent)
                Toggle("Dynamic Accent from Cover Art", isOn: $theme.dynamicAccentEnabled)
                    .tint(accent)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Theme Gallery")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(MystifyThemePreset.allCases) { preset in
                                let selected = theme.preset == preset
                                Button {
                                    theme.preset = preset
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [preset.topTint, preset.baseBackground],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 68, height: 42)
                                            Circle()
                                                .fill(preset.accent)
                                                .frame(width: 18, height: 18)
                                        }
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(selected ? preset.accent : Color.white.opacity(0.15), lineWidth: selected ? 2 : 1)
                                        )
                                        Text(preset.name)
                                            .font(.caption2.weight(selected ? .bold : .regular))
                                            .foregroundStyle(selected ? .white : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if theme.liquidGlassEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Glass Opacity")
                                .font(.caption)
                            Spacer()
                            Text("\(Int(theme.glassOpacity * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $theme.glassOpacity, in: 0.25...1.0)
                            .tint(accent)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Ambient Glow")
                                .font(.caption)
                            Spacer()
                            Text("\(Int(theme.ambientGlow * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $theme.ambientGlow, in: 0.0...1.0)
                            .tint(accent)
                    }
                }
            }
        }
    }

    private var audioSection: some View {
        settingsCard(title: "Audio Quality & DSP", icon: "waveform.circle.fill") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Streaming Quality")
                        .font(.subheadline)
                    Spacer()
                    Picker("Quality", selection: Binding(
                        get: { store.audioQuality },
                        set: { store.updateAudioQuality($0) }
                    )) {
                        ForEach(AudioQualityOption.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }
                    .tint(accent)
                }

                HStack {
                    Text("Loudness Normalization")
                        .font(.subheadline)
                    Spacer()
                    Picker("Loudness", selection: Binding(
                        get: { store.loudnessOption },
                        set: {
                            store.loudnessOption = $0
                            store.applyLoudness()
                        }
                    )) {
                        ForEach(LoudnessOption.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }
                    .tint(accent)
                }

                Divider().overlay(Color.white.opacity(0.1))

                NavigationLink {
                    EqualizerView()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Equalizer, Sound Effects & Pitch Shifter")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text(eqSummaryText)
                                .font(.caption)
                                .foregroundStyle(accent)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var eqSummaryText: String {
        var parts: [String] = []
        if store.eqEnabled {
            parts.append(store.eqProMode ? "12-Band Pro EQ" : "6-Band Basic EQ")
        }
        if store.eqEffect != .none {
            parts.append(store.eqEffect.label)
        }
        if abs(store.pitchSemitones) >= 0.1 {
            parts.append(String(format: "Pitch %+.1f st", store.pitchSemitones))
        }
        return parts.isEmpty ? "Off • Tap to configure 6/12-band EQ, 8 DSP effects & pitch" : parts.joined(separator: " • ")
    }

    private var playbackSection: some View {
        settingsCard(title: "Playback & Everyday Listening", icon: "play.circle.fill") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Shuffle Algorithm")
                        .font(.subheadline)
                    Spacer()
                    Picker("Shuffle Mode", selection: Binding(
                        get: { store.shuffleMode },
                        set: {
                            store.shuffleMode = $0
                            store.applyShuffleMode()
                        }
                    )) {
                        ForEach(ShuffleModeOption.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .tint(accent)
                }

                Toggle("Gapless Playback", isOn: Binding(
                    get: { store.gaplessEnabled },
                    set: {
                        store.gaplessEnabled = $0
                        store.applyTransitions()
                    }
                ))
                .tint(accent)

                Toggle("Smart Crossfade (Preserve Album Flow)", isOn: Binding(
                    get: { store.smartCrossfade },
                    set: {
                        store.smartCrossfade = $0
                        store.applyPlaybackOptions()
                    }
                ))
                .tint(accent)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Crossfade Duration")
                            .font(.subheadline)
                        Spacer()
                        Text(store.crossfadeSeconds == 0 ? "Off" : "\(Int(store.crossfadeSeconds)) s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(
                        get: { store.crossfadeSeconds },
                        set: {
                            store.crossfadeSeconds = $0
                            store.applyTransitions()
                        }
                    ), in: 0...12, step: 1)
                    .tint(accent)
                }

                Divider().overlay(Color.white.opacity(0.1))

                Toggle("Keep Manual Queue When Switching Song", isOn: Binding(
                    get: { store.keepQueue },
                    set: {
                        store.keepQueue = $0
                        store.applyPlaybackOptions()
                    }
                ))
                .tint(accent)

                Toggle("Auto-Advance Next Track", isOn: Binding(
                    get: { store.autoAdvance },
                    set: {
                        store.autoAdvance = $0
                        store.applyPlaybackOptions()
                    }
                ))
                .tint(accent)

                Toggle("Auto-Pause When Headphones Disconnect", isOn: Binding(
                    get: { store.pauseOnDisconnect },
                    set: {
                        store.pauseOnDisconnect = $0
                        store.applyPlaybackOptions()
                    }
                ))
                .tint(accent)
            }
        }
    }

    private var storageSection: some View {
        settingsCard(title: "Storage & Audio Cache", icon: "internaldrive.fill") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Cached Audio")
                        .font(.subheadline)
                    Spacer()
                    Text("\(store.cacheStats.formattedSize) (\(store.cacheStats.file_count) files)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Cache Size Limit")
                        .font(.subheadline)
                    Spacer()
                    Picker("Limit", selection: Binding(
                        get: { store.cacheLimitMB },
                        set: { store.updateCacheLimit(mb: $0) }
                    )) {
                        Text("256 MB").tag(UInt64(256))
                        Text("512 MB").tag(UInt64(512))
                        Text("1 GB").tag(UInt64(1024))
                        Text("2 GB").tag(UInt64(2048))
                        Text("4 GB").tag(UInt64(4096))
                    }
                    .tint(accent)
                }

                Button(role: .destructive) {
                    Task { await store.clearAudioCache() }
                } label: {
                    Label("Clear Audio Cache", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var networkSection: some View {
        settingsCard(title: "Network & Proxy", icon: "network") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Proxy Mode")
                        .font(.subheadline)
                    Spacer()
                    Picker("Mode", selection: $store.proxySettings.mode) {
                        Text("Auto (System)").tag("auto")
                        Text("Direct (Off)").tag("off")
                        Text("HTTP").tag("http")
                        Text("SOCKS4").tag("socks4")
                        Text("SOCKS5").tag("socks5")
                    }
                    .tint(accent)
                }

                if store.proxySettings.mode != "auto" && store.proxySettings.mode != "off" {
                    HStack(spacing: 8) {
                        TextField("Host (e.g. 127.0.0.1)", text: $store.proxySettings.host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(8)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        TextField("Port", text: $proxyPortText)
                            .keyboardType(.numberPad)
                            .frame(width: 80)
                            .padding(8)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if store.proxySettings.mode == "http" || store.proxySettings.mode == "socks5" {
                        TextField("Username (optional)", text: $store.proxySettings.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(8)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        SecureField("Password (optional)", text: $store.proxySettings.password)
                            .padding(8)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                Button {
                    if let port = UInt16(proxyPortText) {
                        store.proxySettings.port = port
                    }
                    Task { await store.saveProxySettings() }
                } label: {
                    Text("Apply Proxy Settings")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
            }
        }
    }

    private var aboutAndUpdatesSection: some View {
        settingsCard(title: "About & Direct Updates", icon: "info.circle.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Rust Core Engine")
                    Spacer()
                    Text("v\(store.engineVersion)")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                HStack {
                    Text("Audio Output")
                    Spacer()
                    Text("CoreAudio + AVAudioSession")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                Divider().overlay(Color.white.opacity(0.1))

                Text("SideStore / AltStore Direct Update Source")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Button {
                    UIPasteboard.general.string = sideStoreSourceURL
                    store.showToast("SideStore Source URL copied")
                } label: {
                    Label("Copy SideStore Source URL", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.bordered)
                .tint(accent)
            }
        }
    }

    private func settingsCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.white)
            content()
        }
        .padding(16)
        .mystifyGlassCard(cornerRadius: 20)
    }
}
