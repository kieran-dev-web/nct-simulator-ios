import SwiftUI
import UIKit

enum AppAppearance: Int, CaseIterable, Identifiable {
    case dark = 0
    case system = 1
    case light = 2

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .dark: return "暗色座舱"
        case .system: return "跟随系统"
        case .light: return "浅色"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .system: return nil
        case .light: return .light
        }
    }
}

/// NineCockpit signature palette (inspired by original desktop #10161C slate + #65E6CA mint + #FFAB86 coral).
enum CockpitTheme {
    static let canvas = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x10 / 255.0, green: 0x16 / 255.0, blue: 0x1C / 255.0, alpha: 1)
            : UIColor(red: 0xF2 / 255.0, green: 0xF5 / 255.0, blue: 0xF8 / 255.0, alpha: 1)
    })

    static let card = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x17 / 255.0, green: 0x21 / 255.0, blue: 0x28 / 255.0, alpha: 1)
            : UIColor.white
    })

    static let fieldBackground = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x10 / 255.0, green: 0x17 / 255.0, blue: 0x1D / 255.0, alpha: 1)
            : UIColor(red: 0xF4 / 255.0, green: 0xF7 / 255.0, blue: 0xFA / 255.0, alpha: 1)
    })

    static let border = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x2A / 255.0, green: 0x38 / 255.0, blue: 0x43 / 255.0, alpha: 1)
            : UIColor(red: 0xDC / 255.0, green: 0xE4 / 255.0, blue: 0xEC / 255.0, alpha: 1)
    })

    static let accent = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x65 / 255.0, green: 0xE6 / 255.0, blue: 0xCA / 255.0, alpha: 1)
            : UIColor(red: 0x0E / 255.0, green: 0x9F / 255.0, blue: 0x84 / 255.0, alpha: 1)
    })

    static let accentSoft = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x1B / 255.0, green: 0x33 / 255.0, blue: 0x33 / 255.0, alpha: 1)
            : UIColor(red: 0xE6 / 255.0, green: 0xF7 / 255.0, blue: 0xF3 / 255.0, alpha: 1)
    })

    static let accentButtonText = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x0A / 255.0, green: 0x18 / 255.0, blue: 0x1A / 255.0, alpha: 1)
            : UIColor.white
    })

    static let warning = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF / 255.0, green: 0xAB / 255.0, blue: 0x86 / 255.0, alpha: 1)
            : UIColor(red: 0xD9 / 255.0, green: 0x5B / 255.0, blue: 0x26 / 255.0, alpha: 1)
    })

    static let danger = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0xFF / 255.0, green: 0x7A / 255.0, blue: 0x7A / 255.0, alpha: 1)
            : UIColor(red: 0xD6 / 255.0, green: 0x36 / 255.0, blue: 0x36 / 255.0, alpha: 1)
    })

    static let textPrimary = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0xED / 255.0, green: 0xF4 / 255.0, blue: 0xF9 / 255.0, alpha: 1)
            : UIColor(red: 0x14 / 255.0, green: 0x1E / 255.0, blue: 0x26 / 255.0, alpha: 1)
    })

    static let textSecondary = Color(UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0x9F / 255.0, green: 0xAB / 255.0, blue: 0xBA / 255.0, alpha: 1)
            : UIColor(red: 0x5A / 255.0, green: 0x6B / 255.0, blue: 0x7A / 255.0, alpha: 1)
    })
}

// MARK: - Reusable Cockpit UI Components

struct CockpitCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CockpitTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(CockpitTheme.border, lineWidth: 1)
        )
    }
}

struct CockpitSectionHeader: View {
    let title: String
    let icon: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(CockpitTheme.accent)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CockpitTheme.textPrimary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(CockpitTheme.textSecondary)
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.14))
        .clipShape(Capsule())
    }
}

struct CockpitPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? CockpitTheme.accentButtonText : CockpitTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                isEnabled
                    ? CockpitTheme.accent.opacity(configuration.isPressed ? 0.82 : 1.0)
                    : CockpitTheme.border.opacity(0.6)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.99 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct CockpitSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.medium))
            .foregroundStyle(isEnabled ? CockpitTheme.textPrimary : CockpitTheme.textSecondary.opacity(0.6))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(CockpitTheme.fieldBackground.opacity(configuration.isPressed ? 0.6 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(CockpitTheme.border, lineWidth: 1)
            )
    }
}

enum Haptics {
    private static let impactLight = UIImpactFeedbackGenerator(style: .light)
    private static let notifGen = UINotificationFeedbackGenerator()

    static func light() {
        impactLight.impactOccurred()
    }
    static func success() {
        notifGen.notificationOccurred(.success)
    }
    static func error() {
        notifGen.notificationOccurred(.error)
    }
}

// MARK: - iOS 26 / iOS 27 Liquid Glass Adaptive Chrome

extension View {
    /// Floats cleanly above iOS 26/27's floating Liquid Glass TabBar with native optical refraction,
    /// while falling back to a docked ultraThinMaterial bar on iOS 16–18.
    @ViewBuilder
    func cockpitFloatingBottomBar() -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
        } else {
            self
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Divider().overlay(CockpitTheme.border)
                }
        }
#else
        self
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) {
                Divider().overlay(CockpitTheme.border)
            }
#endif
    }

    /// Clean floating container for top segmented controls on iOS 26/27 without double-glass halo
    /// (since native .segmented Picker already renders as Liquid Glass on iOS 26/27).
    @ViewBuilder
    func cockpitFloatingTopBar() -> some View {
        if #available(iOS 26.0, *) {
            self
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        } else {
            self
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(CockpitTheme.canvas)
        }
    }
}
