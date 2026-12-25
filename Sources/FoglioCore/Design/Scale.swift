import SwiftUI

// Sizes shared by every page. They live on `Theme` next to the colours, so a
// view takes everything about its look from one place.

extension Theme {
    /// A length that follows the text size, in whole points.
    static func scaled(_ length: CGFloat) -> CGFloat { (length * Appearance.current.textScale).rounded() }

    /// Text sizes. `document` is the body of notes and task descriptions.
    enum TextSize: CGFloat, CaseIterable {
        case micro = 10, caption = 11, label = 12, body = 13, document = 14, heading = 15, title = 22, display = 26
        var points: CGFloat { (rawValue * Appearance.current.textScale * 2).rounded() / 2 }
    }

    enum IconSize: CGFloat, CaseIterable {
        case small = 12, regular = 15, large = 18, hero = 32
        var points: CGFloat { scaled(rawValue) }
    }

    /// Heights. Buttons, fields, tabs and menu rows are all `control`. They grow
    /// with the text inside them.
    enum Size {
        static var control: CGFloat { scaled(28) }
        static var row: CGFloat { scaled(32) }
        static var listRow: CGFloat { scaled(36) }
        static var bar: CGFloat { scaled(44) }
    }

    enum Radius {
        static let small: CGFloat = 5
        static let control: CGFloat = 7
        static let card: CGFloat = 10
        static let panel: CGFloat = 14
        static let pill: CGFloat = 20
    }
}

extension View {
    /// The square hit area of an icon button.
    func iconButtonFrame() -> some View { frame(width: Theme.Size.control, height: Theme.Size.control) }
}
