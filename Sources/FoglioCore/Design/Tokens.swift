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
                ? ShadowSpec(color: .black.opacity(0.6), radius: 20, y: 16)
                : ShadowSpec(color: Color(hex: text, alpha: 0.22), radius: 18, y: 14),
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

/// The accent, picked separately from the theme. Each has values for light and
/// dark surfaces that keep labels and links readable.
enum AccentColor: String, CaseIterable, Identifiable {
    case blue, indigo, violet, pink, orange, amber, green, teal, graphite

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// `fill` is a button, `label` the text on it, and `ink` accented text.
    typealias Tones = (fill: UInt32, label: UInt32, ink: UInt32)

    var light: Tones {
        switch self {
        case .blue: (0x0B6DEB, 0xFFFFFF, 0x0A5CC7)
        case .indigo: (0x4F50C4, 0xFFFFFF, 0x4143A8)
        case .violet: (0x7446BE, 0xFFFFFF, 0x6239A5)
        case .pink: (0xB03A70, 0xFFFFFF, 0x972F5E)
        case .orange: (0xB5501F, 0xFFFFFF, 0x934016)
        case .amber: (0xE09A2B, 0x1B1E23, 0x85560B)
        case .green: (0x2C7547, 0xFFFFFF, 0x23623B)
        case .teal: (0x17727A, 0xFFFFFF, 0x125F66)
        case .graphite: (0x2B2D31, 0xFFFFFF, 0x1B1E23)
        }
    }

    var dark: Tones {
        switch self {
        case .blue: (0x1F6FEB, 0xFFFFFF, 0x8DB9FF)
        case .indigo: (0x9C9DF2, 0x14161A, 0xB9BAF8)
        case .violet: (0xB597F0, 0x14161A, 0xCBB5F6)
        case .pink: (0xE88DB4, 0x14161A, 0xF1ADCA)
        case .orange: (0xEE9A6B, 0x14161A, 0xF5B591)
        case .amber: (0xE5AE55, 0x14161A, 0xF0C681)
        case .green: (0x86C392, 0x14161A, 0xA4D5AD)
        case .teal: (0x6CC4C4, 0x14161A, 0x93D7D6)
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
            .make(isDark: false, desk: 0xF1F1F3, bg: 0xFBFBFC, surface: 0xFFFFFF, raised: 0xFFFFFF, field: 0xF6F6F8, codeBg: 0xF6F6F8,
                  text: 0x101114, muted: 0x5E6169, accent: accent, ok: 0x3A7358, clay: 0xA2481F)
        case .paper:
            .make(isDark: false, desk: 0xE0DACE, bg: 0xF4F0E8, surface: 0xFCFAF5, raised: 0xFFFEFB, field: 0xF1ECE2, codeBg: 0xEFE9DD,
                  text: 0x27231D, muted: 0x6B6254, accent: accent, ok: 0x376E54, clay: 0xA2481F)
        case .dark:
            .make(isDark: true, desk: 0x0B0C0E, bg: 0x16171A, surface: 0x1D1F22, raised: 0x26282C, field: 0x16171A, codeBg: 0x111214,
                  text: 0xEAEBED, muted: 0x9297A0, accent: accent, ok: 0x7CC497, clay: 0xE0876A, invMuted: 0x5B6069)
        case .midnight:
            .make(isDark: true, desk: 0x080B14, bg: 0x111624, surface: 0x182031, raised: 0x202A3E, field: 0x111624, codeBg: 0x0C111D,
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
