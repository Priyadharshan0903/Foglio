import SwiftUI

// Sizes shared by every page. They live on `Theme` next to the colours, so a
// view takes everything about its look from one place.

extension Theme {
    /// A length that follows the text size, in whole points.
    static func scaled(_ length: CGFloat) -> CGFloat { (length * Appearance.current.textScale).rounded() }

    /// Padding that follows the spacing setting.
    static func spaced(_ length: CGFloat) -> CGFloat { (length * Appearance.current.spacing).rounded() }

    /// Text sizes. `document` is the body of notes and task descriptions.
    enum TextSize: CGFloat, CaseIterable {
        case micro = 10, caption = 11, label = 12, body = 13, document = 14, heading = 15, title = 22, display = 26
        var points: CGFloat { (rawValue * Appearance.current.textScale * 2).rounded() / 2 }
        /// Large enough for a font with tight spacing.
        var isDisplay: Bool { self == .title || self == .display }
    }

    enum IconSize: CGFloat, CaseIterable {
        case small = 12, regular = 16, large = 18, hero = 32
        var points: CGFloat { scaled(rawValue) }
    }

    /// Heights. Buttons, fields, tabs and menu rows are all `control`. They grow
    /// with the text inside them.
    enum Size {
        static var control: CGFloat { scaled(30 * Appearance.current.spacing) }
        static var row: CGFloat { scaled(34 * Appearance.current.spacing) }
        static var listRow: CGFloat { scaled(40 * Appearance.current.spacing) }
        /// The title of a page and the line below it.
        static var header: CGFloat { scaled(68 * Appearance.current.spacing) }
        static var bar: CGFloat { scaled(48 * Appearance.current.spacing) }
        /// The space at the left of a page.
        static var gutter: CGFloat { spaced(20) }
    }

    /// Corners. They keep their proportions when the setting changes.
    enum Radius {
        private static func corner(_ radius: CGFloat) -> CGFloat { (radius * Appearance.current.cornerRadius / 9 * 2).rounded() / 2 }
        static var small: CGFloat { corner(6) }
        static var control: CGFloat { corner(9) }
        static var card: CGFloat { corner(13) }
        static var panel: CGFloat { corner(18) }
        static var pill: CGFloat { corner(24) }
    }
}

extension View {
    /// The square hit area of an icon button.
    func iconButtonFrame() -> some View { frame(width: Theme.Size.control, height: Theme.Size.control) }
}
