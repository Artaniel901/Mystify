import SwiftUI
import UIKit

struct ConnectJamSheetView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var jamInput = ""
    @State private var listenOnThisDevice = true
    @State private var remoteVolume: Double = 70
    @State private var copiedInvite = false

    private var accent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    connectStatusHeader
                    devicesSection
                    remoteVolumeSection
                    jamSection
                }
                .padding(16)
            }
            .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
            .navigationTitle("Devices & Jam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.refreshConnectDevices()
                        Task { await store.refreshJam() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh devices and Jam")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                store.refreshConnectDevices()
                if let activeDev = store.connect.devices.first(where: { $0.is_active }) {
                    remoteVolume = Double(activeDev.volume * 100.0)
                }
                Task { await store.refreshJam() }
            }
        }
    }

    private var connectStatusHeader: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(store.connect.connected ? accent : Color.orange)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.connect.connected ? "Spotify Connect Active" : "Connecting to Spotify...")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(store.connect.status)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
            }
            Spacer()
            if store.isControllingRemote {
                Button("This iPhone") {
                    store.transferToThisPhone()
                }
                .font(.caption.bold())
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .foregroundStyle(.black)
            }
        }
        .padding(14)
        .mystifyGlassCard(cornerRadius: 16)
    }

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Select a Device")
                .font(.headline)
                .foregroundStyle(.white)

            if store.connect.devices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "hifispeaker.2")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No other Spotify devices found yet. Open Spotify or Mystify on your PC to see it here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .mystifyGlassCard(cornerRadius: 16)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.connect.devices) { device in
                        Button {
                            if !device.is_active && device.can_transfer {
                                store.transferPlayback(to: device)
                            }
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: device.systemImage)
                                    .font(.title3)
                                    .foregroundStyle(device.is_active ? accent : .white.opacity(0.8))
                                    .frame(width: 34)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(device.name)
                                            .font(.body.weight(device.is_active ? .semibold : .regular))
                                            .foregroundStyle(device.is_active ? accent : .white)
                                        if device.is_self {
                                            Text("THIS IPHONE")
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.white.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.white.opacity(0.85))
                                        }
                                    }
                                    Text(device.is_active ? "Currently active • \(device.subtitle)" : device.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.65))
                                }

                                Spacer()

                                if device.is_active {
                                    Image(systemName: "waveform")
                                        .foregroundStyle(accent)
                                } else if device.can_transfer {
                                    Text("Switch")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.8))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.white.opacity(0.12), in: Capsule())
                                }
                            }
                            .padding(14)
                            .mystifyGlassCard(cornerRadius: 16)
                        }
                        .buttonStyle(.plain)
                        .disabled(device.is_offline)
                        .opacity(device.is_offline ? 0.45 : 1.0)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var remoteVolumeSection: some View {
        if let active = store.connect.devices.first(where: { $0.is_active && !$0.is_self && !$0.disable_volume }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("\(active.name) Volume", systemImage: "speaker.wave.2.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(remoteVolume))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $remoteVolume, in: 0...100, step: 1) { editing in
                    if !editing {
                        store.setRemoteVolume(deviceId: active.id, percent: Int(remoteVolume))
                    }
                }
                .tint(accent)
            }
            .padding(14)
            .mystifyGlassCard(cornerRadius: 16)
        }
    }

    private var jamSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Spotify Jam", systemImage: "person.2.wave.2.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if store.isJamBusy {
                    ProgressView().tint(accent)
                }
            }

            if store.jam.active, let session = store.jam.session {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.jam.is_host ? "You are hosting a Jam" : "In a Spotify Jam")
                                .font(.subheadline.bold())
                                .foregroundStyle(accent)
                            Text("\(session.session_members.count) participant(s) connected")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                    }

                    if let invite = store.jam.invite_url, let shareURL = URL(string: invite) {
                        HStack(spacing: 10) {
                            Button {
                                UIPasteboard.general.string = invite
                                copiedInvite = true
                                store.showToast("Jam invite link copied")
                            } label: {
                                Label(copiedInvite ? "Copied" : "Copy Link", systemImage: copiedInvite ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)

                            ShareLink(item: shareURL) {
                                Label("Share", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                        }
                    }

                    if store.jam.is_host {
                        Toggle("Guests can only add to queue", isOn: Binding(
                            get: { session.queue_only_mode },
                            set: { val in Task { await store.setJamQueueOnly(val) } }
                        ))
                        .tint(accent)
                        .font(.subheadline)
                    }

                    if !session.session_members.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Participants")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(session.session_members) { member in
                                HStack(spacing: 10) {
                                    Image(systemName: member.id == session.session_owner_id ? "crown.fill" : "person.circle.fill")
                                        .foregroundStyle(member.id == session.session_owner_id ? .yellow : accent)
                                    Text(member.effectiveName)
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                    Spacer()
                                    if store.jam.is_host && member.id != session.session_owner_id {
                                        Button("Remove", role: .destructive) {
                                            Task { await store.kickJamMember(memberId: member.id) }
                                        }
                                        .font(.caption)
                                    }
                                }
                            }
                        }
                    }

                    Button(role: .destructive) {
                        Task {
                            if store.jam.is_host {
                                await store.endJam()
                            } else {
                                await store.leaveJam()
                            }
                        }
                    } label: {
                        Label(store.jam.is_host ? "End Jam" : "Leave Jam", systemImage: "xmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(16)
                .mystifyGlassCard(cornerRadius: 18)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Listen together in real time with friends on Spotify or Mystify.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))

                    Button {
                        Task { await store.startJam() }
                    } label: {
                        Label("Start a Jam (Premium)", systemImage: "play.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(store.isJamBusy || !store.connect.connected)

                    Divider().overlay(Color.white.opacity(0.12))

                    Text("Join an existing Jam")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)

                    HStack(spacing: 8) {
                        TextField("Paste spotify.link or Jam code", text: $jamInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                        Button("Find") {
                            Task { await store.previewJam(input: jamInput) }
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .disabled(jamInput.trimmingCharacters(in: .whitespaces).isEmpty || store.isJamBusy)
                    }

                    if let preview = store.jamPreview {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Found Jam • \(preview.session.session_members.count) member(s)")
                                .font(.subheadline.bold())
                                .foregroundStyle(accent)

                            Picker("Playback Mode", selection: $listenOnThisDevice) {
                                Text("Listen on this iPhone").tag(true)
                                Text("Host's Speaker (Control Only)").tag(false)
                            }
                            .pickerStyle(.segmented)

                            Button {
                                Task { await store.joinJam(token: preview.token, listenOnThisDevice: listenOnThisDevice) }
                            } label: {
                                Label("Join Jam", systemImage: "person.badge.plus")
                                    .font(.headline)
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(16)
                .mystifyGlassCard(cornerRadius: 18)
            }
        }
    }
}
