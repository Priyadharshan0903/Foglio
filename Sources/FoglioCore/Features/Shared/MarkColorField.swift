import SwiftUI

/// Chooses a color for something that a team's server keeps, or none for an automatic one.
struct MarkColorField: View {
    @Binding var color: String?
    let theme: Theme

    var body: some View {
        let chosen = Mark.allCases.first { $0.code == color }
        ThemedDropdown(title: "Color", theme: theme, value: color == nil ? "Auto color" : chosen?.name ?? "Custom",
                       image: color.map { Self.swatch($0) }, field: true, placeholder: color == nil,
                       options: [DropdownOption("Automatic", selected: color == nil) { color = nil }] + Mark.allCases.map { mark in
            DropdownOption(mark.name, image: Self.swatch(mark.code), selected: mark == chosen) { color = mark.code }
        }).frame(width: Theme.scaled(128))
    }

    static func swatch(_ code: String) -> NSImage { swatch(Color(code: code) ?? .gray) }
    static func swatch(_ color: Color) -> NSImage {
        let color = NSColor(color)
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { box in color.setFill(); NSBezierPath(ovalIn: box).fill(); return true }
    }
}

extension Color {
    /// From "#rrggbb".
    init?(code: String?) {
        guard let code, code.count == 7, code.hasPrefix("#"), let hex = UInt32(code.dropFirst(), radix: 16) else { return nil }
        self.init(hex: hex)
    }
}

extension TeamPlan {
    /// The team's color for a label, or the one that follows from its name.
    func color(ofLabel name: String, _ theme: Theme) -> Color { Color(code: label(named: name)?.color) ?? Mark.named(name).vivid(theme) }
}
