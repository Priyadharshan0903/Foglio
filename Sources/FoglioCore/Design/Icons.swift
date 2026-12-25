import AppKit
import SwiftUI

/// Every icon in the app, from Lucide 1.96.0 (https://lucide.dev, ISC licence in
/// `Resources/Lucide`). Raw values are Lucide's file names.
enum Lucide: String, CaseIterable {
    case alignLeft = "align-left"
    case arrowDown = "arrow-down"
    case arrowLeft = "arrow-left"
    case arrowRight = "arrow-right"
    case arrowUp = "arrow-up"
    case arrowUpDown = "arrow-up-down"
    case ban
    case bold
    case bookmark
    case building = "building-2"
    case calendar
    case chart = "chart-no-axes-column-increasing"
    case check
    case chevronDown = "chevron-down"
    case chevronLeft = "chevron-left"
    case chevronRight = "chevron-right"
    case chevronsUp = "chevrons-up"
    case chevronsUpDown = "chevrons-up-down"
    case chevronUp = "chevron-up"
    case circle
    case circleAlert = "circle-alert"
    case circleCheck = "circle-check"
    case circleDashed = "circle-dashed"
    case circleDot = "circle-dot"
    case circleEllipsis = "circle-ellipsis"
    case circlePlus = "circle-plus"
    case code
    case columns = "columns-3"
    case command
    case copy
    case cornerDownRight = "corner-down-right"
    case cornerUpLeft = "corner-up-left"
    case download
    case ellipsis
    case enter = "corner-down-left"
    case equal
    case fileText = "file-text"
    case files
    case folder
    case gantt = "chart-gantt"
    case hardDrive = "hard-drive"
    case heading
    case highlighter
    case italic
    case keyboard
    case layers
    case link
    case list
    case listChecks = "list-checks"
    case listFilter = "list-filter"
    case listIndentDecrease = "list-indent-decrease"
    case listIndentIncrease = "list-indent-increase"
    case listOrdered = "list-ordered"
    case listTodo = "list-todo"
    case lock
    case minus
    case option
    case palette
    case panelLeft = "panel-left"
    case paperclip
    case pencil
    case pin
    case plus
    case quote = "text-quote"
    case redo = "redo-2"
    case removeFormatting = "remove-formatting"
    case rotateCw = "rotate-cw"
    case search
    case settings
    case shapes
    case shift = "arrow-big-up"
    case smile
    case squarePen = "square-pen"
    case stickyNote = "sticky-note"
    case strikethrough
    case sun
    case table
    case tag
    case terminal
    case trash = "trash-2"
    case triangleAlert = "triangle-alert"
    case type
    case underline
    case undo = "undo-2"
    case upload
    case user
    case users
    case video
    case waypoints
    case x

    @MainActor private static var cache: [String: NSImage] = [:]

    /// A template image at its final size, so native menus can use it too. The
    /// file is a vector, so it stays sharp at any size.
    /// The Control key is drawn as a plain upward chevron.
    static let control = Lucide.chevronUp

    @MainActor func image(_ size: Theme.IconSize = .regular) -> NSImage {
        let points = size.points, key = "\(rawValue) \(points)"
        if let image = Self.cache[key] { return image }
        let image = Bundle.module.url(forResource: rawValue, withExtension: "svg").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
        image.size = NSSize(width: points, height: points)
        image.isTemplate = true
        Self.cache[key] = image
        return image
    }
}

/// Decorative by default: the control or text around it carries the meaning.
struct LucideIcon: View {
    let icon: Lucide
    var size: Theme.IconSize
    init(_ icon: Lucide, _ size: Theme.IconSize = .regular) { self.icon = icon; self.size = size }

    var body: some View {
        Image(nsImage: icon.image(size)).accessibilityHidden(true)
            // Centres the icon on the letters when a row aligns by text.
            .alignmentGuide(.firstTextBaseline) { $0.height * 0.8 }
    }
}

extension Label where Title == Text, Icon == LucideIcon {
    init(_ title: String, icon: Lucide) { self.init { Text(title) } icon: { LucideIcon(icon) } }
}

/// A key combination such as "⇧⌘N", with the modifier keys drawn as icons.
struct ShortcutLabel: View {
    private enum Part { case icon(Lucide), text(String) }
    private let parts: [Part]
    private let spoken: String

    private static let keys: [Character: (icon: Lucide, name: String)] = [
        "⌘": (.command, "Command"), "⇧": (.shift, "Shift"), "⌃": (.control, "Control"), "⌥": (.option, "Option"), "↩": (.enter, "Return"),
        "↑": (.arrowUp, "Up Arrow"), "↓": (.arrowDown, "Down Arrow"), "←": (.arrowLeft, "Left Arrow"), "→": (.arrowRight, "Right Arrow")
    ]

    init(_ shortcut: String) {
        var parts: [Part] = [], spoken = ""
        for character in shortcut {
            if let key = Self.keys[character] {
                parts.append(.icon(key.icon)); spoken += key.name + " "
            } else {
                spoken.append(character)
                if case .text(let text)? = parts.last { parts[parts.count - 1] = .text(text + String(character)) } else { parts.append(.text(String(character))) }
            }
        }
        self.parts = parts
        self.spoken = spoken.trimmingCharacters(in: .whitespaces)
    }

    var spokenLabel: String { spoken }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(parts.indices, id: \.self) { index in
                switch parts[index] {
                case .icon(let icon): LucideIcon(icon, .small)
                case .text(let text): Text(text)
                }
            }
        }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(spoken)
    }
}
