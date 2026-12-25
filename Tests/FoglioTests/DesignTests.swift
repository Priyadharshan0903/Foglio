import Foundation
import SwiftUI
import AppKit
@testable import FoglioCore

func designTokenTests() {
    Check.suite("Design tokens") {
        Check.expect(Theme.light.isDark == false, "light theme is not dark")
        Check.expect(Theme.dark.isDark == true, "dark theme is dark")
    }

    MainActor.assumeIsolated {
        Check.suite("Icons") {
            for icon in Glyph.allCases {
                let image = icon.image(.large)
                Check.expect(image.isValid && image.isTemplate && image.size.width == Theme.IconSize.large.rawValue, "\(icon.rawValue) is bundled")
            }
            Check.equal(ShortcutLabel("⇧⌘N").spokenLabel, "Shift Command N", "shortcuts are read as key names")
            Check.equal(ShortcutLabel("⌘K or ⇧⌘F").spokenLabel, "Command K or Shift Command F", "alternatives keep their words")
            Check.equal(ShortcutLabel("Esc").spokenLabel, "Esc", "plain keys are unchanged")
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

    Check.suite("Appearance — fonts and text sizes") {
        let name = "foglio-appearance-\(UUID())", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); Appearance.current = Appearance() }
        let state = AppState(defaults: defaults)
        Check.expect(state.appearance == Appearance() && defaults.data(forKey: "appearance") == nil, "the default look is used until something is changed")
        Check.equal(Theme.Size.control, 30, "controls keep their size by default")
        Typo.registerBundledFonts()
        let standard = Typo.sansNSFont(13).familyName
        Check.equal(standard, "Geist", "the default font comes with the app")
        Check.equal([Theme.TextSize.title, .display].map { Typo.interfaceNSFont($0).familyName }, ["Inter Tight", "Inter Tight"], "titles use the tighter font")
        Check.expect(Theme.TextSize.allCases.filter { !$0.isDisplay }.allSatisfy { Typo.interfaceNSFont($0).familyName == "Geist" }, "smaller text uses the roomier font")
        let kept = try! JSONDecoder().decode(Appearance.self, from: Data(#"{"interfaceFont":"inter-tight"}"#.utf8))
        state.appearance = kept
        Check.expect(kept.interfaceFont == .interTight && Typo.interfaceNSFont(.caption).familyName == "Inter Tight", "a saved font is used at every size")
        state.appearance = Appearance()
        Check.equal(AppState(defaults: defaults).appearance.interfaceFont, .foglio, "the default pair is kept after a restart")
        Check.equal([Typeface.geist, .geistMono].map { Typo.font($0, 13).familyName }, ["Geist", "Geist Mono"], "Geist can still be chosen")
        state.appearance.interfaceFont = .init(family: "Helvetica Neue")
        state.appearance.textScale = 1.3
        Check.equal(Typo.sansNSFont(13).familyName, "Helvetica Neue", "the interface uses the chosen font")
        Check.expect(NSFontManager.shared.weight(of: Typo.sansNSFont(13, .semibold)) > NSFontManager.shared.weight(of: Typo.sansNSFont(13)), "an installed font keeps its weights")
        Check.equal(Theme.TextSize.body.points, 17, "text grows with the chosen size")
        Check.equal(Theme.Size.control, 39, "controls grow with their text")
        Check.equal((NoteDocument.attributes(for: .body, color: .black)[.font] as! NSFont).familyName, "Helvetica Neue", "notes follow the app font")
        state.appearance.noteFont = .serif; state.appearance.noteSize = 20; state.appearance.noteLineSpacing = 9
        let body = NoteDocument.attributes(for: .body, color: .black)
        Check.expect((body[.font] as! NSFont).familyName != "Helvetica Neue" && (body[.font] as! NSFont).pointSize == 20, "notes can have their own font and size")
        Check.equal((body[.paragraphStyle] as! NSParagraphStyle).lineSpacing, 9, "notes use the chosen line spacing")
        Check.equal(Typo.sansNSFont(13).familyName, "Helvetica Neue", "the note font does not change the app")
        Check.expect(AppState(defaults: defaults).appearance == state.appearance, "the look is kept after a restart")

        var measure = Appearance()
        Check.equal(measure.noteInset(in: 600), 24, "a narrow note uses the space it has")
        Check.equal(measure.noteInset(in: 1120), 200, "a wide page keeps the text centered")
        measure.textScale = 1.25
        Check.equal(measure.noteInset(in: 1120), 110, "larger text gets a wider column")
        measure.noteWidth = Appearance.noteWidths.upperBound
        Check.equal(measure.noteInset(in: 3000), 24, "full width has no limit")
        Check.expect(measure.withStandardText.noteWidth == 720 && measure.withStandardStyle.noteWidth == 1000, "the text width is restored with the text")

        state.appearance.interfaceFont = .init(family: "A font that is not installed")
        Check.equal(Typo.sansNSFont(13).familyName, NSFont.systemFont(ofSize: 13).familyName, "a missing font falls back to the system font")
        defaults.set(Data(#"{"textScale": 9, "noteSize": "large", "codeFont": "system-mono", "future": 1}"#.utf8), forKey: "appearance")
        let damaged = AppState(defaults: defaults).appearance
        Check.expect(damaged.textScale == 1.3 && damaged.noteSize == 14 && damaged.codeFont == .systemMono, "values out of range or unreadable do not break the look")
        let older = try! JSONDecoder().decode(Appearance.self, from: Data(#"{"transparency":true}"#.utf8))
        Check.equal(older.glassClarity, 0.5, "looks saved before the glass setting keep the default glass")
        var clear = Appearance(); clear.glassClarity = 1
        var frosted = Appearance(); frosted.glassClarity = 0
        Appearance.current = clear; let clearPanel = Glass.Film.panel.opacity, clearAccent = Glass.Film.accent.opacity
        Appearance.current = frosted; let frostedPanel = Glass.Film.panel.opacity
        var solid = Appearance(); solid.transparency = false
        Appearance.current = solid
        Check.equal(Glass.Film.panel.opacity, 1, "without transparency every surface is solid")
        Appearance.current = Appearance()
        if Glass.available {
            Check.expect(clearPanel < frostedPanel && clearPanel > 0 && frostedPanel < 1, "clear glass shows more than frosted glass")
            Check.expect(clearAccent > 0.9, "an accent button keeps its color, so its label stays readable")
        }

        let source = "# Title\n- One **bold** `code`\n    - Two\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n```\nlet a = 1\n```"
        Appearance.current = Appearance()
        let view = NoteTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        view.textStorage?.setAttributedString(NoteDocument.decode(source, color: .labelColor))
        Check.equal((view.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as! NSFont).familyName, standard, "notes use the app font by default")
        Appearance.current.noteFont = .system; Appearance.current.noteSize = 18
        view.refreshParagraphs(); view.refreshInlineAppearance()
        Check.expect(NoteDocument.decode(source, color: .labelColor).string == view.string && (view.textStorage!.attribute(.font, at: view.string.utf16.count - 1, effectiveRange: nil) as! NSFont).pointSize > 16, "an open note takes the new size")
        Check.equal(NoteDocument.encode(view.textStorage!), source, "changing the look never changes a note's Markdown")
        Check.expect(Typeface.text.contains(.init(family: "Helvetica Neue")) && !Typeface.text.contains { $0.label.contains("Webdings") || $0.label.contains("Wingdings") }, "the list has text fonts and no picture fonts")
        Check.expect(Typeface.code.contains(.init(family: "Menlo")) && !Typeface.code.contains(.init(family: "Helvetica Neue")), "code fonts have letters of one width")
    }
    Check.suite("Appearance — colors, shape and effects") {
        let name = "foglio-style-\(UUID())", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); Appearance.current = Appearance() }
        let state = AppState(defaults: defaults)
        state.themeMode = .light; state.accent = .teal
        Check.expect(state.theme == ThemeMode.light.theme(accent: .teal), "a theme without changes is used as designed")
        state.appearance.setColor(0xFFF4E0, for: .background, in: .light)
        state.appearance.setColor(0x102030, for: .text, in: .light)
        state.appearance.setColor(0x8800AA, for: .inProgress, in: .light)
        Check.equal(Shade.hex(state.theme.page), 0xFFF4E0, "a chosen background is used for pages")
        Check.equal(Shade.hex(TaskWorkflow.inProgress.color(state.theme)), 0x8800AA, "status marks use the chosen color")
        Check.expect(state.theme.contrastWarning == nil && Shade.contrast(Shade.hex(state.theme.muted), 0xFFF4E0) > 4.5, "secondary text follows new text and stays readable")
        Check.expect(state.theme(for: .dark) == ThemeMode.dark.theme(accent: .teal), "other themes keep their colors")
        for mode in ThemeMode.allCases {
            Check.expect(mode.theme(accent: .teal).contrastWarning == nil, "\(mode.label) is readable as designed")
            for role in [ColorRole.inProgress, .done, .attention] {
                var faint = Appearance()
                faint.setColor(Shade.mix(Shade.hex(mode.theme(accent: .teal).card), 0x808080, 0.1), for: role, in: mode)
                Check.expect(faint.applied(to: mode, accent: .teal).contrastWarning?.contains("cards") == true,
                             "a faint \(role.label.lowercased()) color is pointed out in \(mode.label)")
            }
        }
        for accent: UInt32 in [0xFFE600, 0x101010, 0xFF5A36, 0x00C2A8, 0xFFFFFF] {
            state.appearance.customAccent = accent
            for mode in ThemeMode.allCases {
                let theme = state.theme(for: mode)
                Check.expect(Shade.contrast(Shade.hex(theme.onAccent), accent) >= 4.5 && Shade.contrast(Shade.hex(theme.accentDeep), Shade.hex(theme.page)) >= 4.5,
                             "button text and links are readable with accent \(String(accent, radix: 16)) on \(mode.label)")
            }
        }
        state.appearance.setColor(0xF0E8D8, for: .text, in: .light)
        Check.expect(state.theme.contrastWarning?.contains("background") == true, "text that is hard to read is pointed out")
        state.appearance.setColor(0x24312B, for: .sidebar, in: .light)
        let sidebar = state.theme.onSidebar
        Check.expect(Shade.contrast(Shade.hex(sidebar.text), 0x24312B) > 7 && Shade.contrast(Shade.hex(sidebar.muted), 0x24312B) > 4.5, "a dark sidebar in a light theme gets light text")
        state.appearance.cornerRadius = 0; state.appearance.spacing = 0.85; state.appearance.shadows = false; state.appearance.animations = false
        Check.expect(Theme.Radius.control == 0 && Theme.Radius.panel == 0, "corners can be square")
        Check.equal(Theme.Size.row, 29, "rows can be closer together")
        Check.expect(state.theme.shadowFloat.color == .clear && Motion.isReduced(false), "shadows and animations can be turned off")
        state.appearance.noteSize = 18
        Check.expect(AppState(defaults: defaults).theme == state.theme, "a style is kept after a restart")
        state.appearance = state.appearance.withStandardStyle
        Check.expect(state.theme == ThemeMode.light.theme(accent: .teal) && Theme.Radius.control == 9 && state.appearance.noteSize == 18, "restoring the style keeps the theme, accent and fonts")
        Check.expect(state.appearance.withStandardText == Appearance(), "restoring the text sizes resets the rest")
    }
    Check.suite("Themes — legibility with every accent") {
        for (name, t) in palettes {
            Check.expect(t.isDark == (luminance(t.bg) < luminance(t.text)), "\(name) is honest about being \(t.isDark ? "dark" : "light")")
            Check.expect(contrast(t.text, t.bg) >= 7 && contrast(t.text, t.surface) >= 7, "\(name) text reads on pages and cards")
            Check.expect(contrast(t.text, t.chrome) >= 7 && contrast(t.muted, t.chrome) >= 3.8, "\(name) sidebar labels read (\(ratio(t.muted, t.chrome)))")
            let planes = [t.chrome, t.page, t.card].map(luminance)
            Check.expect(planes[0] < planes[1] && planes[1] < planes[2] && planes[2] <= luminance(t.raised), "\(name) sidebar, page, cards and panels each get lighter")
            Check.expect(luminance(composite(t.lane, over: t.page)) < planes[1], "\(name) lanes lie below the page, so cards stand out")
            for ground in [t.chrome, t.page, t.card, t.raised] {
                Check.expect(contrast(t.accentDeep, composite(t.accentSoft, over: ground)) >= 4.5, "\(name) accented text reads on its own wash")
            }
            // The least of the accent that glass leaves over the brightest or darkest background.
            for behind in [Color.white, .black] {
                Check.expect(contrast(t.onAccent, composite(t.accent.opacity(0.94), over: behind)) >= 4.5, "\(name) button label reads over clear glass")
            }
            for mark in Mark.allCases {
                Check.expect(contrast(mark.color(t), t.page) >= 4 && contrast(mark.color(t), t.card) >= 4, "\(name) \(mark) mark reads on pages and cards")
                Check.expect(contrast(mark.color(t), mark.soft(t)) >= 4.5, "\(name) \(mark) tag reads on its pastel")
            }
            for mark in [Mark.blue, .coral] {
                let line = Color(nsColor: mark.tile.line), fill = Color(nsColor: mark.tile.fill.withAlphaComponent(0.14))
                Check.expect(contrast(line, composite(fill, over: t.card)) >= 3, "\(name) \(mark) sub-item icon reads on cards")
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
        // TaskStatusManager.swift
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
