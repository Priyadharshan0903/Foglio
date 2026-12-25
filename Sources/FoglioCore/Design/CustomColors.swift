import AppKit
import SwiftUI

/// The colors that can be changed on top of a theme. Raw values are stored.
enum ColorRole: String, CaseIterable, Identifiable {
    case background, sidebar, cards, text, secondaryText, inProgress, done, attention
    var id: String { rawValue }
    var label: String {
        switch self {
        case .background: "Background"
        case .sidebar: "Sidebar"
        case .cards: "Cards and panels"
        case .text: "Text"
        case .secondaryText: "Secondary text"
        case .inProgress: "In progress"
        case .done: "Done"
        case .attention: "Overdue and urgent"
        }
    }

    func color(in theme: Theme) -> Color {
        switch self {
        case .background: theme.page
        case .sidebar: theme.chrome
        case .cards: theme.card
        case .text: theme.text
        case .secondaryText: theme.muted
        case .inProgress: theme.progress
        case .done: theme.done
        case .attention: theme.attention
        }
    }
}

/// Color arithmetic on 0xRRGGBB values.
enum Shade {
    static func hex(_ color: Color) -> UInt32 {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
        func part(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return part(rgb.redComponent) << 16 | part(rgb.greenComponent) << 8 | part(rgb.blueComponent)
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ amount: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { result, shift in
            let from = Double(a >> shift & 0xFF), to = Double(b >> shift & 0xFF)
            return result | UInt32((from + (to - from) * amount).rounded()) << shift
        }
    }

    /// The WCAG contrast ratio, from 1 to 21.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            zip([16, 8, 0], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
                let value = Double(hex >> UInt32(part.0) & 0xFF) / 255
                return sum + part.1 * (value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
            }
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// The color moved toward black or white until it can be read as text.
    static func readable(_ color: UInt32, on ground: UInt32) -> UInt32 {
        let end: UInt32 = contrast(0xFFFFFF, ground) > contrast(0, ground) ? 0xFFFFFF : 0
        return stride(from: 0.0, through: 1, by: 0.05).lazy.map { mix(color, end, $0) }.first { contrast($0, ground) >= 4.5 } ?? end
    }
}

extension Appearance {
    func color(_ role: ColorRole, in mode: ThemeMode) -> UInt32? { colors[mode.rawValue]?[role.rawValue] }

    mutating func setColor(_ hex: UInt32?, for role: ColorRole, in mode: ThemeMode) {
        var own = colors[mode.rawValue] ?? [:]
        own[role.rawValue] = hex
        colors[mode.rawValue] = own.isEmpty ? nil : own
    }

    /// The theme with every chosen color in place. Shades that depend on a
    /// changed color, such as hairlines on new text, follow it.
    func applied(to mode: ThemeMode, accent: AccentColor) -> Theme {
        let base = mode.theme(accent: accent)
        guard customAccent != nil || lineStrength != 1 || !shadows || colors[mode.rawValue]?.isEmpty == false else { return base }
        var theme = base
        func own(_ role: ColorRole) -> UInt32? { color(role, in: mode) }
        if let background = own(.background) {
            if theme.isDark { theme.bg = Color(hex: background) } else { theme.surface = Color(hex: background) }
            theme.field = Color(hex: Shade.mix(background, Shade.hex(theme.text), 0.05))
            theme.codeBg = theme.field
        }
        if let cards = own(.cards) {
            theme.raised = Color(hex: cards)
            if theme.isDark { theme.surface = Color(hex: cards) }
        }
        theme.sidebar = own(.sidebar).map { Color(hex: $0) }
        if let text = own(.text) {
            theme.text = Color(hex: text)
            theme.muted = Color(hex: Shade.mix(text, Shade.hex(theme.page), 0.34))
            theme.invBg = theme.text; theme.invText = theme.page
        }
        if let secondary = own(.secondaryText) { theme.muted = Color(hex: secondary) }
        if own(.text) != nil || lineStrength != 1 {
            theme.line = theme.text.opacity((theme.isDark ? 0.10 : 0.09) * lineStrength)
            theme.lineSoft = theme.text.opacity((theme.isDark ? 0.07 : 0.06) * lineStrength)
        }
        if let accent = customAccent {
            theme.accent = Color(hex: accent)
            theme.onAccent = Color(hex: Shade.contrast(0xFFFFFF, accent) >= Shade.contrast(0x14161A, accent) ? 0xFFFFFF : 0x14161A)
            theme.accentSoft = Color(hex: accent, alpha: 0.16)
            theme.accentDeep = Color(hex: Shade.readable(accent, on: Shade.hex(theme.page)))
        }
        theme.ownProgress = own(.inProgress).map { Color(hex: $0) }
        theme.ownDone = own(.done).map { Color(hex: $0) }
        theme.ownAttention = own(.attention).map { Color(hex: $0) }
        if !shadows {
            theme.shadowFloat = ShadowSpec(color: .clear, radius: 0, y: 0); theme.shadowWin = theme.shadowFloat
        }
        return theme
    }
}

extension Theme {
    /// State colors, used for status marks, lanes and dates.
    var progress: Color { ownProgress ?? Mark.amber.color(self) }
    var done: Color { ownDone ?? Mark.green.color(self) }
    /// The one strong color, kept for what needs notice: overdue, urgent, blocked.
    var attention: Color { ownAttention ?? Color(hex: isDark ? 0xFF7A66 : 0xD23B2A) }

    /// A dark sidebar beside light pages, or the reverse, gets its own text color.
    var onSidebar: Theme {
        guard let sidebar else { return self }
        let ground = Shade.hex(sidebar)
        guard Shade.contrast(Shade.hex(text), ground) < 4.5 || Shade.contrast(Shade.hex(muted), ground) < 3 else { return self }
        let ink: UInt32 = Shade.contrast(0xFFFFFF, ground) >= Shade.contrast(0x14161A, ground) ? 0xFFFFFF : 0x14161A
        var theme = self
        theme.text = Color(hex: ink); theme.muted = Color(hex: Shade.mix(ink, ground, 0.28))
        theme.line = theme.text.opacity(0.12); theme.lineSoft = theme.text.opacity(0.08)
        return theme
    }

    /// The places where text is hard to read, or nil when all of it is fine.
    /// State colors count too, because due dates and column headings use them.
    var contrastWarning: String? {
        func low(_ text: Color, _ ground: Color, _ limit: Double) -> Bool { Shade.contrast(Shade.hex(text), Shade.hex(ground)) < limit }
        let secondary = [muted, progress, done, attention]
        let places = [(page, "the background"), (card, "cards")].filter { ground, _ in
            low(text, ground, 4.5) || secondary.contains { low($0, ground, 3) }
        }.map(\.1)
        return places.isEmpty ? nil : "Text may be hard to read on \(places.formatted(.list(type: .and).locale(Locale(identifier: "en")))). Choose colors that are further apart."
    }
}
