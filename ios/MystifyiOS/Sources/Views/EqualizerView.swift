import SwiftUI

struct EqualizerView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager

    private let proLabels = ["30", "60", "95", "150", "250", "400", "630", "1k", "2.4k", "4.8k", "8k", "15k"]
    private let basicIndices = [1, 3, 5, 7, 8, 11]

    private let presets: [(String, [Float])] = [
        ("Flat", Array(repeating: 0, count: 12)),
        ("Bass Boost", [4.5, 4.0, 3.0, 1.5, 0.5, 0, 0, 0, 0.5, 1.0, 1.5, 1.5]),
        ("Vocal", [-1.5, -1.0, -0.5, 1.0, 2.5, 3.5, 3.0, 2.0, 1.0, 0, -0.5, -1.0]),
        ("Electronic", [3.5, 3.0, 1.5, 0, -0.5, 0.5, 1.5, 2.0, 2.5, 3.0, 2.5, 2.0]),
        ("Acoustic", [1.5, 1.5, 1.0, 0.5, 1.5, 1.5, 1.0, 1.5, 1.5, 1.0, 0.5, 0]),
        ("Late Night", [2.0, 1.5, 0.5, 0, -0.5, -0.5, 0, 0.5, 1.0, 1.5, 1.0, 0.5])
    ]

    private var accent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    private var activeBandIndices: [Int] {
        store.eqProMode ? Array(0..<12) : basicIndices
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                eqHeaderCard
                presetsCard
                bandsCard
                effectsCard
                pitchShifterCard
                Spacer(minLength: 90)
            }
            .padding(16)
        }
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle("Equalizer & DSP")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var eqHeaderCard: some View {
        VStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { store.eqEnabled },
                set: {
                    store.eqEnabled = $0
                    store.applyEqualizer()
                }
            )) {
                Label("Enable Equalizer", systemImage: "slider.vertical.3")
                    .font(.headline)
            }
            .tint(accent)

            Picker("Mode", selection: Binding(
                get: { store.eqProMode },
                set: {
                    store.eqProMode = $0
                    store.applyEqualizer()
                }
            )) {
                Text("Basic (6-Band)").tag(false)
                Text("Pro (12-Band)").tag(true)
            }
            .pickerStyle(.segmented)

            Toggle(isOn: Binding(
                get: { store.eqAutoPreamp },
                set: {
                    store.eqAutoPreamp = $0
                    store.applyEqualizer()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic Headroom Preamp")
                        .font(.subheadline)
                    Text("Prevents clipping (current: \(String(format: "%+.1f dB", store.eqMeasuredPreampDb)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            if !store.eqAutoPreamp {
                HStack {
                    Text("Preamp")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { Double(store.eqPreampDb) },
                        set: {
                            store.eqPreampDb = Float($0)
                            store.applyEqualizer()
                        }
                    ), in: -12...6, step: 0.5)
                    .tint(accent)
                    Text(String(format: "%+.1f dB", store.eqPreampDb))
                        .font(.caption.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }
            }
        }
        .padding(16)
        .mystifyGlassCard(cornerRadius: 18)
    }

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Presets")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.0) { name, gains in
                        Button(name) {
                            store.eqEnabled = true
                            store.eqGains = gains
                            store.applyEqualizer()
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private var bandsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.eqProMode ? "12-Band Pro Filter (-6 to +6 dB)" : "6-Band Basic Filter (-6 to +6 dB)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Reset") {
                    store.eqGains = Array(repeating: 0, count: 12)
                    store.applyEqualizer()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
            }

            ForEach(activeBandIndices, id: \.self) { idx in
                HStack(spacing: 10) {
                    Text("\(proLabels[idx]) Hz")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 52, alignment: .leading)

                    Slider(value: Binding(
                        get: { Double(store.eqGains[idx]) },
                        set: {
                            store.eqGains[idx] = Float($0)
                            store.applyEqualizer()
                        }
                    ), in: -6...6, step: 0.5)
                    .tint(accent)

                    Text(String(format: "%+.1f", store.eqGains[idx]))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .padding(16)
        .mystifyGlassCard(cornerRadius: 18)
        .opacity(store.eqEnabled ? 1.0 : 0.5)
    }

    private var effectsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sound Effects (Real-Time DSP)", systemImage: "waveform.path.ecg")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                ForEach(EqSoundEffect.allCases) { effect in
                    let selected = store.eqEffect == effect
                    Button {
                        store.eqEffect = effect
                        store.applyEqualizer()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: effect.icon)
                                .font(.caption)
                            Text(effect.label)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)
                        .background(
                            selected ? accent : Color.white.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .foregroundStyle(selected ? .black : .white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .mystifyGlassCard(cornerRadius: 18)
    }

    private var pitchShifterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Pitch & Key Shifter", systemImage: "tuningfork")
                    .font(.headline)
                Spacer()
                Text(store.pitchSemitones == 0 ? "Original Key" : String(format: "%+.1f st", store.pitchSemitones))
                    .font(.subheadline.monospacedDigit().bold())
                    .foregroundStyle(store.pitchSemitones == 0 ? .secondary : accent)
            }

            Slider(value: Binding(
                get: { Double(store.pitchSemitones) },
                set: {
                    store.pitchSemitones = Float($0)
                    store.applyEqualizer()
                }
            ), in: -12...12, step: 0.5)
            .tint(accent)

            HStack(spacing: 10) {
                Button("-1 st") {
                    store.pitchSemitones = max(-12, store.pitchSemitones - 1)
                    store.applyEqualizer()
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)

                Button("Reset (0)") {
                    store.pitchSemitones = 0
                    store.applyEqualizer()
                }
                .buttonStyle(.bordered)
                .tint(accent)
                .frame(maxWidth: .infinity)

                Button("+1 st") {
                    store.pitchSemitones = min(12, store.pitchSemitones + 1)
                    store.applyEqualizer()
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
            }

            Toggle("Reset pitch on next track", isOn: Binding(
                get: { store.pitchCurrentOnly },
                set: {
                    store.pitchCurrentOnly = $0
                    store.applyEqualizer()
                }
            ))
            .tint(accent)
            .font(.subheadline)
        }
        .padding(16)
        .mystifyGlassCard(cornerRadius: 18)
    }
}
