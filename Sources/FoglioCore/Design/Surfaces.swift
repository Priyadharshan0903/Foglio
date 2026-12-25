import SwiftUI

/// Surfaces and marks shared by every page, derived from the palette so all
/// fourteen themes keep the same hierarchy: window frame, page, card.
extension Theme {
    /// The window frame and sidebar, one step behind the page.
    var chrome: Color {
        Color(nsColor: NSColor(isDark ? desk : bg).blended(withFraction: isDark ? 0.38 : 0.28, of: NSColor(isDark ? bg : desk)) ?? NSColor(bg))
    }
    /// The page content sits on.
    var page: Color { isDark ? bg : surface }
    /// Cards and grouped rows on a page.
    var card: Color { isDark ? surface : raised }
    /// Neutral feedback, so the accent is left for the primary action.
    var hover: Color { text.opacity(isDark ? 0.06 : 0.05) }
    var selected: Color { text.opacity(isDark ? 0.10 : 0.08) }
    /// Board columns and grouped headers.
    var track: Color { text.opacity(isDark ? 0.025 : 0.035) }
}

/// Fixed marks for projects, labels and task state. Each has a light and a
/// dark value that stays readable on every palette.
enum Mark: Int, CaseIterable {
    case blue, green, violet, amber, teal, pink, coral

    func color(_ theme: Theme) -> Color {
        let (dark, light): (UInt32, UInt32) = switch self {
        case .blue: (0x79ADFF, 0x2A5FC6)
        case .green: (0x62C98D, 0x1D7846)
        case .violet: (0xB79CFF, 0x6A46C6)
        case .amber: (0xF0B64A, 0x8F5F00)
        case .teal: (0x55CBC4, 0x0F7377)
        case .pink: (0xF592BD, 0xAF376F)
        case .coral: (0xFF8063, 0xC23F22)
        }
        return Color(hex: theme.isDark ? dark : light)
    }

    /// A project keeps its colour between launches without storing anything.
    /// `Hasher` is seeded per process, so this uses FNV-1a instead.
    static func named(_ name: String) -> Mark {
        let hash = name.lowercased().utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        // The low bits alone repeat for similar names, so fold the high bits in.
        return allCases[Int((hash ^ (hash >> 29)) % UInt64(allCases.count))]
    }
}

struct ProjectMark: View {
    let name: String
    @Environment(\.theme) private var theme
    var body: some View {
        RoundedRectangle(cornerRadius: 2.5).fill(Mark.named(name).color(theme))
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }
}
