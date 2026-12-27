import SwiftUI

/// Surfaces and marks shared by every page, derived from the palette so every
/// theme keeps the same hierarchy: window frame, page, card, panel. Each step is
/// lighter than the one below it, in dark themes too.
extension Theme {
    /// The window frame and sidebar, one step behind the page.
    var chrome: Color { sidebar ?? desk }
    /// The page content sits on.
    var page: Color { isDark ? bg : surface }
    /// Cards and grouped rows on a page.
    var card: Color { isDark ? surface : raised }
    /// Neutral feedback, so the accent is left for the primary action.
    var hover: Color { text.opacity(isDark ? 0.06 : 0.05) }
    var selected: Color { text.opacity(isDark ? 0.10 : 0.08) }
    /// Behind a board lane. It is darker than the page in every theme, so the
    /// cards on it stand out. A lighter lane in a dark theme would hide them.
    var lane: Color { isDark ? .black.opacity(0.24) : text.opacity(0.05) }
    /// Property columns and grouped headers.
    var track: Color { text.opacity(isDark ? 0.025 : 0.035) }
}

/// Fixed marks for projects, labels and task state. Each has a light and a
/// dark value that stays readable on every palette.
enum Mark: Int, CaseIterable {
    case blue, green, violet, amber, teal, pink, coral

    /// `ink` is for text, `soft` goes behind it, and `tone` is for icons and bars.
    private var hex: (ink: UInt32, darkInk: UInt32, soft: UInt32, tone: UInt32) {
        switch self {
        case .blue: (0x3D68A3, 0x9FBEEE, 0xDCE8FA, 0x7FA6DE)
        case .green: (0x35704F, 0x97CDAE, 0xD8EEE1, 0x7DBB98)
        case .violet: (0x6853A0, 0xC1B1EE, 0xE6DFF9, 0xA593DB)
        case .amber: (0x7D5A1F, 0xE3C68C, 0xF9EACB, 0xDDB56A)
        case .teal: (0x2F6B6B, 0x8FCBC7, 0xD3ECEA, 0x74B9B4)
        case .pink: (0x96466A, 0xEAAEC6, 0xF9E0E9, 0xDB93B0)
        case .coral: (0x9A4B3B, 0xEFAE9F, 0xFBE1DB, 0xE0988A)
        }
    }
    var name: String { "\(self)".capitalized }
    /// What a team's server stores for this color.
    var code: String { String(format: "#%06x", hex.tone) }
    /// Readable as text, on a page or on `soft`.
    func color(_ theme: Theme) -> Color { Color(hex: theme.isDark ? hex.darkInk : hex.ink) }
    /// For icons, bars and washes that carry no text.
    func vivid(_ theme: Theme) -> Color { Color(hex: theme.isDark ? hex.tone : Shade.mix(hex.tone, hex.ink, 0.3)) }
    /// The pastel behind a tag or an avatar.
    func soft(_ theme: Theme) -> Color { theme.isDark ? Color(hex: Shade.mix(Shade.hex(theme.surface), hex.tone, 0.28)) : Color(hex: hex.soft) }
    /// For images that look the same in every theme.
    var tile: (fill: NSColor, ink: NSColor, line: NSColor) {
        (NSColor(Color(hex: Shade.mix(hex.soft, hex.tone, 0.45))), NSColor(Color(hex: Shade.mix(hex.ink, 0, 0.25))), NSColor(Color(hex: Shade.mix(hex.tone, hex.ink, 0.4))))
    }

    /// A project keeps its colour between launches without storing anything.
    /// `Hasher` is seeded per process, so this uses FNV-1a instead.
    static func named(_ name: String, among marks: [Mark] = Mark.allCases) -> Mark {
        let hash = name.lowercased().utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        // The low bits alone repeat for similar names, so fold the high bits in.
        return marks[Int((hash ^ (hash >> 29)) % UInt64(marks.count))]
    }
}
