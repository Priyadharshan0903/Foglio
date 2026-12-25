import Foundation
import SwiftUI
import AppKit
@testable import FoglioCore

func designTokenTests() {
    Check.suite("Design tokens") {
        Check.expect(Theme.light.isDark == false, "light theme is not dark")
        Check.expect(Theme.dark.isDark == true, "dark theme is dark")
    }

    Check.suite("Icons") {
        for icon in Icon.allCases {
            Check.expect(!icon.path(scaledTo: 17).isEmpty, "\(icon.rawValue) renders a path")
        }
    }
}

func iconAlignmentTests() {
    Check.suite("Icons — optically centred") {
        // Stacked in a 34pt column, an icon a point off-centre is visible as a
        // wobble. Every glyph's bounding box should sit centred in its box.
        for icon in Icon.allCases {
            let box = icon.path(scaledTo: 24).boundingRect
            let offsetX = abs(box.midX - 12)
            let offsetY = abs(box.midY - 12)
            Check.expect(
                offsetX < 0.01 && offsetY < 0.01,
                "\(icon.rawValue) is centred (off by \(String(format: "%.2f", offsetX)), \(String(format: "%.2f", offsetY)))"
            )
        }
    }

    Check.suite("Icons — scale cleanly") {
        // Centring must not change how big a glyph is, only where it sits.
        for icon in Icon.allCases {
            let small = icon.path(scaledTo: 12).boundingRect
            let large = icon.path(scaledTo: 24).boundingRect
            let ratio = large.width > 0 ? small.width / large.width : 0.5
            Check.expect(
                abs(ratio - 0.5) < 0.01,
                "\(icon.rawValue) halves cleanly at half the size"
            )
        }
    }
}

/// Every palette in the picker, checked for the things a palette can quietly
/// get wrong: ink you can't read on its own ground, a button label lost in its
/// accent, or a preference name that stops resolving.
func themeTests() {
    Check.suite("Themes — the list and saved preferences") {
        Check.equal(ThemeMode.allCases.map(\.rawValue), ["light", "paper", "dark", "midnight"], "stored theme names stay the same")
        Check.equal(AccentColor.allCases.map(\.rawValue),
                    ["blue", "indigo", "violet", "pink", "orange", "amber", "green", "teal", "graphite"], "stored accent names stay the same")
        Check.equal(Set(palettes.map { "\($0.theme)" }).count, palettes.count, "no two combinations are the same colours")

        // Every theme that shipped before accents were separate.
        let dark = ["dark", "midnight", "ember", "carbon", "aubergine", "deepSea", "darkMonochrome"]
        for name in ["light", "paper", "harbor", "blossom", "meadow", "porcelain", "whiteMonochrome"] + dark {
            let saved = ThemeMode.restore(theme: name, accent: nil)
            Check.equal(saved?.theme.isDark, dark.contains(name), "\(name) opens as a matching light or dark theme")
        }
        Check.expect(ThemeMode.restore(theme: "unknown", accent: nil) == nil && ThemeMode.restore(theme: nil, accent: nil) == nil,
                     "unknown or missing preferences use the default")

        let suite = "FoglioThemeTest-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("paper", forKey: "theme")
        let state = AppState(defaults: defaults)
        Check.expect(state.themeMode == .paper && state.accent == .orange, "an older Paper preference keeps its orange accent")
        state.themeMode = .light
        let reopened = AppState(defaults: defaults)
        Check.expect(reopened.themeMode == .light && reopened.accent == .orange, "changing only the theme keeps the accent after a relaunch")
        reopened.accent = .teal
        Check.expect(AppState(defaults: defaults).accent == .teal && AppState(defaults: defaults).themeMode == .light, "an accent survives a relaunch")
    }

    Check.suite("Themes — legibility with every accent") {
        for (name, t) in palettes {
            Check.expect(t.isDark == (luminance(t.bg) < luminance(t.text)), "\(name) is honest about being \(t.isDark ? "dark" : "light")")
            Check.expect(contrast(t.text, t.bg) >= 7 && contrast(t.text, t.surface) >= 7, "\(name) text reads on pages and cards")
            Check.expect(contrast(t.text, t.chrome) >= 7 && contrast(t.muted, t.chrome) >= 3.8, "\(name) sidebar labels read (\(ratio(t.muted, t.chrome)))")
            for mark in Mark.allCases {
                Check.expect(contrast(mark.color(t), t.page) >= 4 && contrast(mark.color(t), t.card) >= 4, "\(name) \(mark) mark reads on pages and cards")
            }
            Check.expect((10...45).contains(hueDegrees(t.clay)), "\(name) warning ink is warm")
        }
    }
}

/// Every theme with every accent.
private let palettes: [(name: String, theme: Theme)] = ThemeMode.allCases.flatMap { mode in
    AccentColor.allCases.map { ("\(mode.label) \($0.label)", mode.theme(accent: $0)) }
}

/// sRGB relative luminance (WCAG 2.1).
private func luminance(_ color: Color) -> Double {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
    func channel(_ raw: CGFloat) -> Double {
        let v = Double(raw)
        return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(rgb.redComponent)
        + 0.7152 * channel(rgb.greenComponent)
        + 0.0722 * channel(rgb.blueComponent)
}

/// Contrast of `fg` painted on `bg`.
///
/// `fg` is composited first: several tokens are translucent — the light
/// palettes' `invMuted` is the ground at 60% over the ink — and reading their
/// components raw would score a colour that never reaches the screen.
private func contrast(_ fg: Color, _ bg: Color) -> Double {
    let (l1, l2) = (luminance(composite(fg, over: bg)), luminance(bg))
    let (hi, lo) = l1 > l2 ? (l1, l2) : (l2, l1)
    return (hi + 0.05) / (lo + 0.05)
}

private func composite(_ fg: Color, over bg: Color) -> Color {
    guard let f = NSColor(fg).usingColorSpace(.sRGB),
          let b = NSColor(bg).usingColorSpace(.sRGB) else { return fg }
    let a = f.alphaComponent
    guard a < 1 else { return fg }
    return Color(
        .sRGB,
        red: Double(f.redComponent * a + b.redComponent * (1 - a)),
        green: Double(f.greenComponent * a + b.greenComponent * (1 - a)),
        blue: Double(f.blueComponent * a + b.blueComponent * (1 - a)),
        opacity: 1
    )
}

private func ratio(_ a: Color, _ b: Color) -> String {
    String(format: "%.1f:1", contrast(a, b))
}

/// Hue in degrees.
private func hueDegrees(_ color: Color) -> Int {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
    return Int((rgb.hueComponent * 360).rounded())
}

/// Every foreground/background pair the app paints text in clears WCAG AA.
func themeSurfaceTests() {
    // Each pair is (what it is, ink, ground). Sources are the call sites.
    let pairs: [(String, KeyPath<Theme, Color>, KeyPath<Theme, Color>)] = [
        ("body text on the ground", \.text, \.bg),
        ("text on a card", \.text, \.surface),
        ("text on a raised card", \.text, \.raised),
        ("muted meta on a card", \.muted, \.surface),
        ("muted text in a field", \.muted, \.field),
        ("muted on a raised card", \.muted, \.raised),
        // MainWindowView.swift:151
        ("an active rail icon", \.accentDeep, \.bg),
        // NoteEditor.swift:212, CalendarView.swift:178
        ("an accented link or meta", \.accentDeep, \.surface),
        ("a button label", \.onAccent, \.accent),
        // TasksView.swift:592
        ("COMPLETED TODAY", \.ok, \.surface),
        // TasksView.swift:551 — the tick inside a checked box
        ("a task's tick", \.bg, \.ok),
        // TrashView.swift:92
        ("warning ink", \.clay, \.surface),
        // NotesView.swift:502
        ("the notes selection tick", \.surface, \.accentDeep),
        // SettingsView.swift:353-367 — the inverted Shortcuts card
        ("the shortcuts card", \.invText, \.invBg),
        ("the shortcuts card's muted rows", \.invMuted, \.invBg),
        // BlockView.swift:221 — syntax in a code block
        ("a code comment", \.muted, \.codeBg),
        ("a code string", \.ok, \.codeBg),
        ("a code number", \.clay, \.codeBg),
        ("a code keyword", \.accentDeep, \.codeBg),
        ("code identifiers", \.text, \.codeBg),
    ]

    Check.suite("Themes — every surface the app paints text on") {
        for (what, ink, ground) in pairs {
            let worst = palettes.min { contrast($0.theme[keyPath: ink], $0.theme[keyPath: ground]) < contrast($1.theme[keyPath: ink], $1.theme[keyPath: ground]) }!
            Check.expect(contrast(worst.theme[keyPath: ink], worst.theme[keyPath: ground]) >= 4.5,
                         "\(what): weakest is \(worst.name) at \(ratio(worst.theme[keyPath: ink], worst.theme[keyPath: ground]))")
        }
    }
}
