import SwiftUI

enum MystifyThemePreset: String, CaseIterable, Identifiable {
    case mystifyMint = "mystify_mint"
    case aurora = "aurora"
    case midnight = "midnight"
    case dusk = "dusk"
    case emerald = "emerald"
    case rose = "rose"
    case terminal = "terminal"
    case blueprint = "blueprint"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .mystifyMint: return "Mystify Mint"
        case .aurora: return "Aurora"
        case .midnight: return "Midnight"
        case .dusk: return "Dusk"
        case .emerald: return "Emerald"
        case .rose: return "Rose Glass"
        case .terminal: return "Terminal"
        case .blueprint: return "Blueprint"
        }
    }

    var accent: Color {
        switch self {
        case .mystifyMint: return Color(red: 0.34, green: 0.91, blue: 0.82)
        case .aurora: return Color(red: 0.64, green: 0.50, blue: 1.00)
        case .midnight: return Color(red: 0.38, green: 0.62, blue: 1.00)
        case .dusk: return Color(red: 0.96, green: 0.56, blue: 0.38)
        case .emerald: return Color(red: 0.19, green: 0.84, blue: 0.52)
        case .rose: return Color(red: 0.96, green: 0.42, blue: 0.66)
        case .terminal: return Color(red: 0.36, green: 0.96, blue: 0.48)
        case .blueprint: return Color(red: 0.30, green: 0.78, blue: 0.98)
        }
    }

    var topTint: Color {
        switch self {
        case .mystifyMint: return Color(red: 0.06, green: 0.18, blue: 0.19)
        case .aurora: return Color(red: 0.16, green: 0.09, blue: 0.28)
        case .midnight: return Color(red: 0.07, green: 0.11, blue: 0.22)
        case .dusk: return Color(red: 0.22, green: 0.11, blue: 0.10)
        case .emerald: return Color(red: 0.06, green: 0.19, blue: 0.13)
        case .rose: return Color(red: 0.22, green: 0.08, blue: 0.16)
        case .terminal: return Color(red: 0.05, green: 0.13, blue: 0.07)
        case .blueprint: return Color(red: 0.05, green: 0.14, blue: 0.24)
        }
    }

    var baseBackground: Color {
        switch self {
        case .mystifyMint: return Color(red: 0.06, green: 0.07, blue: 0.09)
        case .terminal: return Color(red: 0.03, green: 0.05, blue: 0.04)
        case .blueprint: return Color(red: 0.04, green: 0.07, blue: 0.12)
        default: return Color(red: 0.05, green: 0.05, blue: 0.07)
        }
    }
}

@MainActor
final class ThemeManager: ObservableObject {
    @Published var preset: MystifyThemePreset {
        didSet { UserDefaults.standard.set(preset.rawValue, forKey: "mystify.theme.preset") }
    }
    @Published var liquidGlassEnabled: Bool {
        didSet { UserDefaults.standard.set(liquidGlassEnabled, forKey: "mystify.theme.liquidGlass") }
    }
    @Published var dynamicAccentEnabled: Bool {
        didSet { UserDefaults.standard.set(dynamicAccentEnabled, forKey: "mystify.theme.dynamicAccent") }
    }
    @Published var glassOpacity: Double {
        didSet { UserDefaults.standard.set(glassOpacity, forKey: "mystify.theme.glassOpacity") }
    }
    @Published var ambientGlow: Double {
        didSet { UserDefaults.standard.set(ambientGlow, forKey: "mystify.theme.ambientGlow") }
    }

    init() {
        let defaults = UserDefaults.standard
        let savedPreset = defaults.string(forKey: "mystify.theme.preset") ?? MystifyThemePreset.mystifyMint.rawValue
        self.preset = MystifyThemePreset(rawValue: savedPreset) ?? .mystifyMint
        self.liquidGlassEnabled = defaults.object(forKey: "mystify.theme.liquidGlass") as? Bool ?? true
        self.dynamicAccentEnabled = defaults.object(forKey: "mystify.theme.dynamicAccent") as? Bool ?? true
        let op = defaults.double(forKey: "mystify.theme.glassOpacity")
        self.glassOpacity = op > 0.05 ? op : 0.72
        let glow = defaults.double(forKey: "mystify.theme.ambientGlow")
        self.ambientGlow = glow > 0.05 ? glow : 0.55
    }

    func activeAccent(for track: Track?) -> Color {
        if dynamicAccentEnabled, let trackColor = MystifyFormat.color(from: track?.color) {
            return trackColor
        }
        return preset.accent
    }
}

struct MystifyBackdrop: View {
    @EnvironmentObject private var theme: ThemeManager
    var dynamicColor: Color?

    var body: some View {
        ZStack {
            theme.preset.baseBackground

            if theme.liquidGlassEnabled {
                let glowColor = (theme.dynamicAccentEnabled ? dynamicColor : nil) ?? theme.preset.topTint
                RadialGradient(
                    colors: [
                        glowColor.opacity(0.45 * theme.ambientGlow),
                        theme.preset.topTint.opacity(0.28 * theme.ambientGlow),
                        Color.clear
                    ],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 520
                )
                RadialGradient(
                    colors: [
                        theme.preset.accent.opacity(0.16 * theme.ambientGlow),
                        Color.clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 10,
                    endRadius: 420
                )
            }
        }
        .ignoresSafeArea()
    }
}

struct MystifyGlassCardModifier: ViewModifier {
    @EnvironmentObject private var theme: ThemeManager
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        if theme.liquidGlassEnabled {
            content
                .background(.ultraThinMaterial.opacity(theme.glassOpacity), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
        } else {
            content
                .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        }
    }
}

extension View {
    func mystifyGlassCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(MystifyGlassCardModifier(cornerRadius: cornerRadius))
    }
}
