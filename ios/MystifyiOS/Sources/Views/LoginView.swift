import SafariServices
import SwiftUI
import UIKit

struct LoginView: View {
    @EnvironmentObject private var store: MystifyStore
    @State private var safariItem: IdentifiableURL?
    @State private var copiedCode = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.09, blue: 0.25),
                    Color(red: 0.05, green: 0.05, blue: 0.08),
                    Color.black
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                VStack(spacing: 12) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 0.72, green: 0.56, blue: 1.0), Color(red: 0.34, green: 0.78, blue: 0.96)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("Mystify")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Native Rust Spotify engine on iPhone")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }

                if let code = store.deviceCode {
                    VStack(spacing: 16) {
                        Text("Enter or approve this code in Spotify")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))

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
                                    .foregroundStyle(copiedCode ? .green : .white.opacity(0.75))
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
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.56, green: 0.42, blue: 0.98))
                        }

                        if store.isPollingLogin {
                            HStack(spacing: 8) {
                                ProgressView().tint(.white)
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
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .padding(.horizontal, 24)
                } else {
                    VStack(spacing: 14) {
                        Button {
                            Task { await store.startDeviceLogin() }
                        } label: {
                            Label("Sign in with Spotify", systemImage: "person.badge.key.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 54)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.56, green: 0.42, blue: 0.98))
                        .padding(.horizontal, 28)

                        if let msg = store.authMessage {
                            Text(msg)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.7))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                        }
                    }
                }

                Spacer()

                Text("Engine v\(store.engineVersion) • AES-256 Keychain Protected")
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
        vc.preferredControlTintColor = UIColor(red: 0.64, green: 0.50, blue: 1.0, alpha: 1.0)
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
