import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: MystifyStore

    private let eqBandLabels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "6k", "8k", "12k", "16k"]

    private let presets: [(String, [Float])] = [
        ("Flat", Array(repeating: 0, count: 12)),
        ("Bass Boost", [6, 5, 4, 2, 0, 0, 0, 0, 1, 1, 2, 2]),
        ("Vocal", [-2, -1, 0, 2, 4, 4, 3, 2, 1, 0, -1, -1]),
        ("Electronic", [5, 4, 2, 0, -1, 1, 2, 3, 4, 4, 3, 2]),
        ("Acoustic", [2, 2, 1, 1, 2, 2, 1, 2, 2, 1, 1, 0])
    ]

    var body: some View {
        Form {
            Section("Account") {
                HStack {
                    Label("Signed in as", systemImage: "person.circle.fill")
                    Spacer()
                    Text(store.username ?? "Spotify User")
                        .foregroundStyle(.secondary)
                }
                Button("Sign Out", role: .destructive) {
                    Task { await store.logout() }
                }
            }

            Section("Streaming Audio Quality") {
                Picker("Quality", selection: Binding(
                    get: { store.audioQuality },
                    set: { store.updateAudioQuality($0) }
                )) {
                    ForEach(AudioQualityOption.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
            }

            Section("Playback Transitions") {
                Toggle("Gapless Playback", isOn: Binding(
                    get: { store.gaplessEnabled },
                    set: {
                        store.gaplessEnabled = $0
                        store.applyTransitions()
                    }
                ))
                VStack(alignment: .leading) {
                    HStack {
                        Text("Crossfade")
                        Spacer()
                        Text(store.crossfadeSeconds == 0 ? "Off" : "\(Int(store.crossfadeSeconds)) s")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(
                        get: { store.crossfadeSeconds },
                        set: {
                            store.crossfadeSeconds = $0
                            store.applyTransitions()
                        }
                    ), in: 0...12, step: 1)
                }
            }

            Section("12-Band Equalizer") {
                Toggle("Enable Equalizer", isOn: Binding(
                    get: { store.eqEnabled },
                    set: {
                        store.eqEnabled = $0
                        store.applyEqualizer()
                    }
                ))

                if store.eqEnabled {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(presets, id: \.0) { name, gains in
                                Button(name) {
                                    store.eqGains = gains
                                    store.applyEqualizer()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    ForEach(0..<12, id: \.self) { idx in
                        HStack(spacing: 10) {
                            Text("\(eqBandLabels[idx]) Hz")
                                .font(.caption.monospacedDigit())
                                .frame(width: 48, alignment: .leading)
                            Slider(value: Binding(
                                get: { Double(store.eqGains[idx]) },
                                set: {
                                    store.eqGains[idx] = Float($0)
                                    store.applyEqualizer()
                                }
                            ), in: -12...12, step: 0.5)
                            Text(String(format: "%+.1f", store.eqGains[idx]))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }

            Section("About Mystify iOS") {
                HStack {
                    Text("Rust Core Engine")
                    Spacer()
                    Text("v\(store.engineVersion)")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Audio Backend")
                    Spacer()
                    Text("CoreAudio (cpal + AVAudioSession)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Settings")
    }
}
