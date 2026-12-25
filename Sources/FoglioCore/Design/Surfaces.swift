import SwiftUI

/// Surfaces and marks shared by every page, derived from the palette so every
/// theme keeps the same hierarchy: window frame, page, card.
extension Theme {
    /// The window frame and sidebar, one step behind the page.
    var chrome: Color {
        sidebar ?? Color(nsColor: NSColor(isDark ? desk : bg).blended(withFraction: isDark ? 0.38 : 0.28, of: NSColor(isDark ? bg : desk)) ?? NSColor(bg))
    }
    /// The page content sits on.
    var page: Color { isDark ? bg : surface }
    /// Cards and grouped rows on a page.
    var card: Color { isDark ? surface : raised }
    /// Neutral feedback, so the accent is left for the primary action.
    var hover: Color { text.opacity(isDark ? 0.06 : 0.05) }
    var selected: Color { text.opacity(isDark ? 0.10 : 0.08) }
    /// Behind a board lane, strong enough to separate lanes without a border.
    var lane: Color { text.opacity(isDark ? 0.04 : 0.05) }
    /// Property columns and grouped headers.
    var track: Color { text.opacity(isDark ? 0.025 : 0.035) }
}

/// Fixed marks for projects, labels and task state. Each has a light and a
/// dark value that stays readable on every palette.
enum Mark: Int, CaseIterable {
    case blue, green, violet, amber, teal, pink, coral

    private var hex: (dark: UInt32, light: UInt32) {
        switch self {
        case .blue: (0x79ADFF, 0x0B63D6)
        case .green: (0x62C98D, 0x127A46)
        case .violet: (0xB79CFF, 0x6A46C6)
        case .amber: (0xF0B64A, 0xA35A00)
        case .teal: (0x55CBC4, 0x0F7377)
        case .pink: (0xF592BD, 0xC21F5B)
        case .coral: (0xFF8063, 0xC8321F)
        }
    }
    func color(_ theme: Theme) -> Color { Color(hex: theme.isDark ? hex.dark : hex.light) }
    /// Brighter than `color`, for icons and washes that carry no text.
    func vivid(_ theme: Theme) -> Color {
        guard !theme.isDark else { return color(theme) }
        return switch self {
        case .blue: Color(hex: 0x1A84FF)
        case .green: Color(hex: 0x22B45E)
        case .violet: Color(hex: 0x8B5CF6)
        case .amber: Color(hex: 0xF59E0B)
        case .teal: Color(hex: 0x14B8A6)
        case .pink: Color(hex: 0xEC2F6B)
        case .coral: Color(hex: 0xEF4444)
        }
    }
    /// The deeper shade, which carries white letters on any page.
    var fill: NSColor { NSColor(Color(hex: hex.light)) }

    /// A project keeps its colour between launches without storing anything.
    /// `Hasher` is seeded per process, so this uses FNV-1a instead.
    static func named(_ name: String, among marks: [Mark] = Mark.allCases) -> Mark {
        let hash = name.lowercased().utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        // The low bits alone repeat for similar names, so fold the high bits in.
        return marks[Int((hash ^ (hash >> 29)) % UInt64(marks.count))]
    }
}
