import SwiftUI

// Colour tokens. A theme is a set of surfaces and inks (`ThemeMode`) plus an
// accent the user picks separately (`AccentColor`).

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

struct ShadowSpec: Equatable {
    var color: Color
    var radius: CGFloat
    var y: CGFloat
}

struct Theme: Equatable {
    var isDark: Bool

    // Surfaces
    var desk: Color
    var bg: Color
    var surface: Color
    var raised: Color
    var field: Color
    var codeBg: Color

    // Ink
    var text: Color
    var muted: Color
    var line: Color
    var lineSoft: Color

    // Accent
    var accent: Color
    var onAccent: Color
    var accentDeep: Color
    var accentSoft: Color

    // Semantic
    var ok: Color
    var clay: Color

    // Inverted surface (the Shortcuts card)
    var invBg: Color
    var invText: Color
    var invMuted: Color

    var shadowFloat: ShadowSpec
    var shadowWin: ShadowSpec

    // Chosen in Settings, in place of colors derived from the others.
    var sidebar: Color?
    var ownProgress: Color?
    var ownDone: Color?
    var ownAttention: Color?
}

extension Theme {
    /// Builds a theme from the colours that differ between themes. Hairlines,
    /// washes and shadows are the ink and the ground at fixed opacities.
    static func make(
        isDark: Bool,
        desk: UInt32,
        bg: UInt32,
        surface: UInt32,
        raised: UInt32,
        field: UInt32,
        codeBg: UInt32,
        text: UInt32,
        muted: UInt32,
        accent: AccentColor,
        ok: UInt32,
        clay: UInt32,
        invMuted: UInt32? = nil
    ) -> Theme {
        let ink = Color(hex: text)
        let tones = isDark ? accent.dark : accent.light
        return Theme(
            isDark: isDark,
            desk: Color(hex: desk),
            bg: Color(hex: bg),
            surface: Color(hex: surface),
            raised: Color(hex: raised),
            field: Color(hex: field),
            codeBg: Color(hex: codeBg),
            text: ink,
            muted: Color(hex: muted),
            line: Color(hex: text, alpha: isDark ? 0.10 : 0.09),
            lineSoft: Color(hex: text, alpha: isDark ? 0.07 : 0.06),
            accent: Color(hex: tones.fill),
            onAccent: Color(hex: tones.label),
            accentDeep: Color(hex: tones.ink),
            accentSoft: Color(hex: tones.fill, alpha: isDark ? 0.22 : 0.12),
            ok: Color(hex: ok),
            clay: Color(hex: clay),
            // The inverted card is the palette turned over: the ink becomes the
            // ground and the ground becomes the ink.
            invBg: ink,
            invText: Color(hex: bg),
            invMuted: invMuted.map { Color(hex: $0) } ?? Color(hex: bg, alpha: 0.6),
            shadowFloat: isDark
                ? ShadowSpec(color: .black.opacity(0.5), radius: 20, y: 12)
                : ShadowSpec(color: Color(hex: text, alpha: 0.16), radius: 18, y: 10),
            shadowWin: isDark
                ? ShadowSpec(color: .black.opacity(0.65), radius: 38, y: 32)
                : ShadowSpec(color: Color(hex: text, alpha: 0.28), radius: 35, y: 30)
        )
    }

    static let light = ThemeMode.light.theme
    static let paper = ThemeMode.paper.theme
    static let dark = ThemeMode.dark.theme
    static let midnight = ThemeMode.midnight.theme
}

/// The accent, picked separately from the theme. Fills in one mode have a
/// similar lightness, so no accent is louder than another. Amber is lighter,
/// because it turns brown at the lightness of the rest.
enum AccentColor: String, CaseIterable, Identifiable {
    case blue, indigo, violet, pink, orange, amber, green, teal, graphite

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// `fill` is a button, `label` the text on it, and `ink` accented text.
    typealias Tones = (fill: UInt32, label: UInt32, ink: UInt32)

    var light: Tones {
        switch self {
        case .blue: (0x2566E6, 0xFFFFFF, 0x1D55C5)
        case .indigo: (0x5E5EDE, 0xFFFFFF, 0x4F4FBF)
        case .violet: (0x8155CE, 0xFFFFFF, 0x6D46B0)
        case .pink: (0xC13976, 0xFFFFFF, 0xA42D63)
        case .orange: (0xB84E04, 0xFFFFFF, 0x9D4101)
        case .amber: (0xE8A93A, 0x14161A, 0x7F5712)
        case .green: (0x077F45, 0xFFFFFF, 0x006B39)
        case .teal: (0x017B80, 0xFFFFFF, 0x06676B)
        case .graphite: (0x2B2D31, 0xFFFFFF, 0x1B1E23)
        }
    }

    var dark: Tones {
        switch self {
        case .blue: (0x4E86F7, 0x14161A, 0x86B1FE)
        case .indigo: (0x7980F5, 0x14161A, 0xA0A9FB)
        case .violet: (0x9E79E8, 0x14161A, 0xBAA4F2)
        case .pink: (0xE06597, 0x14161A, 0xEB93B3)
        case .orange: (0xE27B47, 0x14161A, 0xE89F7D)
        case .amber: (0xE9B24C, 0x14161A, 0xF0CC88)
        case .green: (0x5EB47D, 0x14161A, 0x8BC39C)
        case .teal: (0x50AFB4, 0x14161A, 0x84C0C3)
        case .graphite: (0xD4D6DA, 0x14161A, 0xF0F1F3)
        }
    }
}

/// The themes in the order Settings shows them. Raw values are the stored
/// preference.
enum ThemeMode: String, CaseIterable, Identifiable {
    case light, paper, dark, midnight

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var isDark: Bool { self == .dark || self == .midnight }

    /// With the default accent.
    var theme: Theme { theme(accent: .blue) }

    /// Views read this for every colour, so each combination is built once.
    func theme(accent: AccentColor) -> Theme { Self.themes[self]![accent]! }

    private static let themes = Dictionary(uniqueKeysWithValues: allCases.map { mode in
        (mode, Dictionary(uniqueKeysWithValues: AccentColor.allCases.map { ($0, mode.make(accent: $0)) }))
    })

    private func make(accent: AccentColor) -> Theme {
        switch self {
        case .light:
            .make(isDark: false, desk: 0xECEEF2, bg: 0xF7F8FA, surface: 0xF7F8FA, raised: 0xFFFFFF, field: 0xF1F3F6, codeBg: 0xF1F3F6,
                  text: 0x101114, muted: 0x5E6169, accent: accent, ok: 0x3A7358, clay: 0xA2481F)
        case .paper:
            .make(isDark: false, desk: 0xEFEADF, bg: 0xF6F2E9, surface: 0xF6F2E9, raised: 0xFFFDF8, field: 0xF1ECE1, codeBg: 0xEFE9DD,
                  text: 0x27231D, muted: 0x6B6254, accent: accent, ok: 0x376E54, clay: 0xA2481F)
        case .dark:
            .make(isDark: true, desk: 0x0E1014, bg: 0x13151A, surface: 0x1A1D24, raised: 0x222630, field: 0x13151A, codeBg: 0x0E1014,
                  text: 0xEAEBED, muted: 0x9297A0, accent: accent, ok: 0x7CC497, clay: 0xE0876A, invMuted: 0x5B6069)
        case .midnight:
            .make(isDark: true, desk: 0x0A0E18, bg: 0x0F1422, surface: 0x171E2F, raised: 0x202940, field: 0x0F1422, codeBg: 0x0A0E18,
                  text: 0xE4E9F2, muted: 0x8E99AE, accent: accent, ok: 0x7CC497, clay: 0xE0876A, invMuted: 0x565F70)
        }
    }

    /// Reads a saved preference. Before accents were separate there were
    /// fourteen fixed themes, so those open as the closest theme and accent.
    static func restore(theme: String?, accent: String?) -> (theme: ThemeMode, accent: AccentColor)? {
        guard let theme else { return nil }
        if let accent = accent.flatMap(AccentColor.init) { return ThemeMode(rawValue: theme).map { ($0, accent) } }
        return switch theme {
        case "light": (.light, .amber)
        case "paper": (.paper, .orange)
        case "harbor": (.light, .teal)
        case "blossom": (.light, .pink)
        case "meadow": (.light, .green)
        case "porcelain": (.light, .blue)
        case "whiteMonochrome": (.light, .graphite)
        case "dark": (.dark, .green)
        case "midnight": (.midnight, .blue)
        case "ember": (.dark, .amber)
        case "carbon": (.dark, .teal)
        case "aubergine": (.dark, .violet)
        case "deepSea": (.midnight, .teal)
        case "darkMonochrome": (.dark, .graphite)
        default: nil
        }
    }
}

private struct ThemeKey: EnvironmentKey {
    // Matches `AppState.themeMode`'s default, so a view that somehow reads the
    // environment before the window injects the real palette doesn't flash the
    // wrong one.
    static let defaultValue: Theme = .dark
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension View {
    func shadow(_ spec: ShadowSpec) -> some View {
        shadow(color: spec.color, radius: spec.radius, x: 0, y: spec.y)
    }
}
