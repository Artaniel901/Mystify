import SwiftUI

@main
struct MystifyiOSApp: App {
    @StateObject private var store = MystifyStore()
    @StateObject private var theme = ThemeManager()

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environmentObject(store)
                .environmentObject(theme)
                .preferredColorScheme(.dark)
                .task {
                    await store.bootstrap()
                }
        }
    }
}

private struct RootContainerView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        ZStack(alignment: .top) {
            if !store.isInitialized {
                LaunchSplashView()
            } else if store.isAuthenticated {
                MainTabView()
            } else {
                LoginView()
            }

            VStack(spacing: 8) {
                if let error = store.bannerError {
                    StatusPillBanner(
                        icon: "exclamationmark.triangle.fill",
                        iconColor: .yellow,
                        message: error
                    ) {
                        store.bannerError = nil
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let toast = store.toastMessage {
                    StatusPillBanner(
                        icon: "checkmark.circle.fill",
                        iconColor: theme.preset.accent,
                        message: toast
                    ) {
                        store.toastMessage = nil
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .animation(.easeInOut(duration: 0.2), value: store.bannerError != nil)
        .animation(.easeInOut(duration: 0.2), value: store.toastMessage != nil)
    }
}

private struct LaunchSplashView: View {
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        ZStack {
            MystifyBackdrop()

            VStack(spacing: 16) {
                Image("MystifyLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 108, height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .shadow(color: theme.preset.accent.opacity(0.45), radius: 24, y: 6)

                Text("Mystify")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                ProgressView()
                    .tint(theme.preset.accent)
            }
        }
    }
}

private struct StatusPillBanner: View {
    let icon: String
    let iconColor: Color
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(3)
            Spacer(minLength: 4)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
    }
}
