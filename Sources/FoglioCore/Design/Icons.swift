import AppKit
import SwiftUI

/// Every icon in the app, from the free Hugeicons 4.5.1 set
/// (https://hugeicons.com, MIT licence in `Resources/Hugeicons`). Raw values are
/// the file names.
enum Glyph: String, CaseIterable {
    case alignLeft = "text-align-left"
    case arrowDown = "arrow-down-02"
    case arrowLeft = "arrow-left-02"
    case arrowRight = "arrow-right-02"
    case arrowUp = "arrow-up-02"
    case arrowUpDown = "arrow-up-down"
    case ban = "unavailable"
    case bell = "notification-01"
    case bold = "text-bold"
    case bookmark = "bookmark-01"
    case building = "building-03"
    case calendar = "calendar-04"
    case chart = "signal-full-02"
    case check = "tick-02"
    case chevronDown = "arrow-down-01"
    case chevronLeft = "arrow-left-01"
    case chevronRight = "arrow-right-01"
    case chevronsUp = "arrow-up-double"
    case chevronsUpDown = "unfold-more"
    case chevronUp = "arrow-up-01"
    case circle
    case circleAlert = "alert-circle"
    case circleCheck = "checkmark-circle-02"
    case circleDashed = "dashed-line-circle"
    case circleDot = "radio-button"
    case circlePlus = "plus-sign-circle"
    case clock = "clock-01"
    case code = "source-code"
    case columns = "kanban"
    case command
    case copy = "copy-01"
    case cornerDownRight = "corner-down-right"
    case cornerUpLeft = "corner-up-left"
    case download = "download-01"
    case ellipsis = "more-horizontal"
    case enter = "corner-down-left"
    case equal
    case files = "files-01"
    case fileText = "file-02"
    /// Drawn from flag-02 with its cloth filled in.
    case flag = "flag-solid"
    case folder = "folder-01"
    case gantt = "chart-gantt"
    case github
    case hardDrive = "hard-drive"
    case heading
    case highlighter
    case inbox
    case italic = "text-italic"
    case keyboard
    case layers = "layers-01"
    case link = "link-04"
    case list = "left-to-right-list-bullet"
    case listChecks = "check-list"
    case listFilter = "filter-horizontal"
    case listIndentDecrease = "text-indent-less"
    case listIndentIncrease = "text-indent-more"
    case listOrdered = "left-to-right-list-number"
    case listTodo = "task-daily-01"
    case loading = "loading-03"
    case lock = "square-lock-02"
    case minus = "minus-sign"
    case option
    case palette = "paint-board"
    case panelLeft = "sidebar-left"
    case paperclip = "attachment-01"
    case pencil = "pencil-edit-01"
    case pin
    case plug = "plug-socket"
    case plus = "plus-sign"
    case pullRequest = "git-pull-request"
    case quote = "quote-down"
    case redo = "arrow-turn-forward"
    case removeFormatting = "text-clear"
    case rotateCw = "refresh-01"
    case search = "search-01"
    case settings = "settings-01"
    case shapes = "geometric-shapes-01"
    case shift = "arrow-up-big"
    case smile
    case squarePen = "pencil-edit-02"
    case stickyNote = "sticky-note-02"
    case strikethrough = "text-strikethrough"
    case sun = "sun-03"
    case table
    case tag = "tag-01"
    case terminal = "computer-terminal-01"
    case trash = "delete-02"
    case triangleAlert = "alert-02"
    case type = "text-font"
    case underline = "text-underline"
    case undo = "arrow-turn-backward"
    case upload = "upload-01"
    case user
    case users = "user-multiple"
    case video = "video-01"
    case waypoints = "share-08"
    case x = "cancel-01"

    @MainActor private static var cache: [String: NSImage] = [:]

    /// A template image at its final size, so native menus can use it too. The
    /// file is a vector, so it stays sharp at any size.
    /// The Control key is drawn as a plain upward chevron.
    static let control = Glyph.chevronUp

    @MainActor func image(_ size: Theme.IconSize = .regular) -> NSImage {
        let points = size.points, key = "\(rawValue) \(points)"
        if let image = Self.cache[key] { return image }
        let image = Bundle.module.url(forResource: rawValue, withExtension: "svg").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
        image.size = NSSize(width: points, height: points)
        image.isTemplate = true
        Self.cache[key] = image
        return image
    }

    /// Native menus draw template images in the text color, so a colored icon
    /// has its color painted in.
    @MainActor func image(_ size: Theme.IconSize = .regular, tint: Color) -> NSImage {
        let key = "\(rawValue) \(size.points) \(Shade.hex(tint))"
        if let image = Self.cache[key] { return image }
        let mark = image(size), ink = NSColor(tint)
        let image = NSImage(size: mark.size, flipped: false) { bounds in
            mark.draw(in: bounds)
            ink.setFill(); bounds.fill(using: .sourceAtop)
            return true
        }
        Self.cache[key] = image
        return image
    }
}

/// Decorative by default: the control or text around it carries the meaning.
struct GlyphIcon: View {
    let icon: Glyph
    var size: Theme.IconSize
    init(_ icon: Glyph, _ size: Theme.IconSize = .regular) { self.icon = icon; self.size = size }

    var body: some View {
        Image(nsImage: icon.image(size)).accessibilityHidden(true)
            // Centres the icon on the letters when a row aligns by text.
            .alignmentGuide(.firstTextBaseline) { $0.height * 0.8 }
    }
}

extension Label where Title == Text, Icon == GlyphIcon {
    init(_ title: String, icon: Glyph) { self.init { Text(title) } icon: { GlyphIcon(icon) } }
}

/// A key combination such as "⇧⌘N", with the modifier keys drawn as icons.
struct ShortcutLabel: View {
    private enum Part { case icon(Glyph), text(String) }
    private let parts: [Part]
    private let spoken: String

    private static let keys: [Character: (icon: Glyph, name: String)] = [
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
                case .icon(let icon): GlyphIcon(icon, .small)
                case .text(let text): Text(text)
                }
            }
        }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(spoken)
    }
}
