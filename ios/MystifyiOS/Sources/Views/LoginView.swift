import SafariServices
import SwiftUI
import UIKit

struct LoginView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    @State private var safariItem: IdentifiableURL?
    @State private var copiedCode = false

    var body: some View {
        ZStack {
            MystifyBackdrop()

            VStack(spacing: 26) {
                Spacer()

                VStack(spacing: 14) {
                    Image("MystifyLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 112, height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .strokeBorder(theme.preset.accent.opacity(0.45), lineWidth: 1.5)
                        )
                        .shadow(color: theme.preset.accent.opacity(0.4), radius: 26, y: 8)

                    Text("Mystify")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    Text("Native Rust Spotify Engine • Connect • Jam • DSP")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                }

                if let code = store.deviceCode {
                    VStack(spacing: 16) {
                        Text("Enter or approve this code in Spotify")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.82))

                        Button {
                            UIPasteboard.general.string = code.user_code
                            copiedCode = true
                        } label: {
                            HStack(spacing: 10) {
                                Text(code.user_code)
                                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                                    .tracking(3)
                                    .foregroundStyle(.white)
                                Image(systemName: copiedCode ? "checkmark.circle.fill" : "doc.on.doc")
                                    .foregroundStyle(copiedCode ? theme.preset.accent : .white.opacity(0.75))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 14)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .accessibilityLabel("Copy Spotify pairing code \(code.user_code)")

                        if let url = URL(string: code.verification_uri_complete.isEmpty ? code.verification_uri : code.verification_uri_complete) {
                            Button {
                                safariItem = IdentifiableURL(url: url)
                            } label: {
                                Label("Open Spotify Approval", systemImage: "safari.fill")
                                    .font(.headline)
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(theme.preset.accent)
                        }

                        if store.isPollingLogin {
                            HStack(spacing: 8) {
                                ProgressView().tint(theme.preset.accent)
                                Text("Waiting for Spotify confirmation...")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }

                        Button("Cancel", role: .cancel) {
                            store.cancelLogin()
                        }
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                    }
                    .padding(22)
                    .mystifyGlassCard(cornerRadius: 24)
                    .padding(.horizontal, 24)
                } else {
                    VStack(spacing: 14) {
                        Button {
                            Task { await store.startDeviceLogin() }
                        } label: {
                            Label("Sign in with Spotify", systemImage: "person.badge.key.fill")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .frame(height: 54)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.preset.accent)
                        .padding(.horizontal, 28)

                        if let msg = store.authMessage {
                            Text(msg)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.72))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                        }
                    }
                }

                Spacer()

                Text("Engine v\(store.engineVersion) • Apple Keychain AES-256")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.bottom, 16)
            }
        }
        .sheet(item: $safariItem) { item in
            SafariSheet(url: item.url)
                .ignoresSafeArea()
        }
        .onChange(of: store.isAuthenticated) { authenticated in
            if authenticated {
                safariItem = nil
            }
        }
    }
}

private struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

private struct SafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.preferredControlTintColor = UIColor(red: 0.34, green: 0.91, blue: 0.82, alpha: 1.0)
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
