import SwiftUI

// Sizes shared by every page. They live on `Theme` next to the colours, so a
// view takes everything about its look from one place.

extension Theme {
    /// Text sizes. `document` is the body of notes and task descriptions.
    enum TextSize: CGFloat, CaseIterable {
        case micro = 10, caption = 11, label = 12, body = 13, document = 14, heading = 15, title = 22, display = 26
    }

    enum SymbolSize: CGFloat, CaseIterable {
        case small = 10, regular = 12, large = 16, hero = 30
    }

    /// Heights. Buttons, fields, tabs and menu rows are all `control`.
    enum Size {
        static let control: CGFloat = 28
        static let row: CGFloat = 32
        static let listRow: CGFloat = 36
        static let bar: CGFloat = 44
    }

    enum Radius {
        static let small: CGFloat = 5
        static let control: CGFloat = 7
        static let card: CGFloat = 10
        static let panel: CGFloat = 14
        static let pill: CGFloat = 20
    }

    static func symbol(_ size: SymbolSize = .regular, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue, weight: weight)
    }
}

extension View {
    /// The square hit area of an icon button.
    func iconButtonFrame() -> some View { frame(width: Theme.Size.control, height: Theme.Size.control) }
}
