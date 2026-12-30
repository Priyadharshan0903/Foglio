import SwiftUI

/// Keep choices in the presenting view's draft. A label is never used as
/// the identity of a status, list or related task.
struct DropdownOption {
    let title: String
    let symbol: Glyph?
    /// A colored mark in place of `symbol`.
    let image: NSImage?
    let selected: Bool
    let enabled: Bool
    let hint: String?
    /// Shows the title in its own font, in a list of fonts.
    let face: Typeface?
    /// A submenu, in the system menu only.
    var children: [DropdownOption] = []
    var isDivider = false
    /// Off for a choice that is not one of the things being searched, such as "Unassigned".
    var searchable = true
    let action: () -> Void

    /// A line between groups, in the system menu only.
    static var divider: DropdownOption {
        var option = DropdownOption("", enabled: false) {}
        option.isDivider = true
        return option
    }
    static func submenu(_ title: String, _ children: [DropdownOption], symbol: Glyph? = nil) -> DropdownOption {
        var option = DropdownOption(title, symbol) {}
        option.children = children
        return option
    }

    init(_ title: String, _ symbol: Glyph? = nil, image: NSImage? = nil, selected: Bool = false, enabled: Bool = true,
         hint: String? = nil, face: Typeface? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.image = image
        self.selected = selected
        self.enabled = enabled
        self.hint = hint
        self.face = face
        self.action = action
    }
}

/// Fields in a property list have no fill until hovered.
private struct QuietFieldsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var quietFields: Bool {
        get { self[QuietFieldsKey.self] }
        set { self[QuietFieldsKey.self] = newValue }
    }
}

/// A button that offers choices. A short list opens the system menu. With
/// `search`, it opens a panel to find, add or combine choices.
struct ThemedDropdown: View {
    let title: String
    let theme: Theme
    var value: String?
    var symbol: Glyph?
    var image: NSImage?
    var field = false
    /// A bordered button like the page's other actions.
    var outlined = false
    /// Draws the value as a chip in this color.
    var tint: Color?
    var placeholder = false
    /// Leaves the value to the tooltip and VoiceOver, where there is no room for it.
    var iconOnly = false
    /// Unseen until it has keyboard focus or its menu is open, so neither is ever invisible.
    var concealed = false
    var search: String?
    var add: ((String) -> Void)?
    var multiple = false
    /// Puts the best matches at the top instead of keeping the order of `options`.
    var bestFirst = false
    var noMatches = "No matches"
    var options: [DropdownOption]
    @State private var presented = false
    @State private var anchor = MenuAnchor.Reference()
    @Environment(\.quietFields) private var quiet
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: open) {
            HStack(spacing: 7) {
                if let image { Image(nsImage: image).accessibilityHidden(true) } else if let symbol {
                    GlyphIcon(symbol).frame(width: 15)
                }
                if let value, !iconOnly {
                    Text(value).font(Theme.font(.label, .medium)).lineLimit(1)
                        .truncationMode(.tail)
                    if field { Spacer(minLength: 0) }
                    if !outlined || symbol == nil { GlyphIcon(.chevronDown, .small).foregroundStyle(theme.muted) }
                }
            }
            .foregroundStyle(tint ?? (placeholder ? theme.muted : theme.text))
            .padding(.horizontal, outlined ? 11 : 8).frame(height: field ? Theme.Size.row : Theme.Size.control)
            .frame(maxWidth: field ? .infinity : nil, alignment: .leading)
            .background(presented ? theme.accentSoft : tint?.opacity(0.11) ?? .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !presented)
            .modifier(DropdownFrame(outlined: outlined, line: focused || presented ? theme.accentDeep : field && !quiet ? theme.line : .clear, theme: theme))
        }.buttonStyle(.flat).focused($focused).focusEffectDisabled()
            .opacity(concealed && !focused && !presented ? 0 : 1)
            .accessibilityLabel(title).accessibilityValue(value ?? "")
            .help(value.map { title + " · " + $0 } ?? title)
            .background(MenuAnchor(reference: anchor).accessibilityHidden(true))
            .dropdown(isPresented: Binding { presented && search != nil } set: { presented = $0 }) {
                DropdownPanel(title: title, theme: theme, search: search ?? "", add: add, multiple: multiple, bestFirst: bestFirst, noMatches: noMatches,
                              options: options, close: { presented = false })
            }
    }

    private func open() {
        presented.toggle()
        guard presented, search == nil else { return }
        // The menu runs until it closes, so the button finishes its press first.
        DispatchQueue.main.async {
            if let view = anchor.view, view.window != nil { NativeMenu.open(NativeMenu.make(options, theme: theme), below: view) }
            presented = false
        }
    }
}

/// Glass for a dropdown among buttons, a line for one in a form.
private struct DropdownFrame: ViewModifier {
    let outlined: Bool
    let line: Color
    let theme: Theme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        Group {
            if outlined { content.glassControl(theme.raised, line: theme.line, in: shape) } else { content }
        }.overlay { shape.strokeBorder(line).allowsHitTesting(false) }
    }
}

struct DropdownPanel: View {
    let title: String
    let theme: Theme
    let search: String
    var add: ((String) -> Void)?
    var multiple = false
    var bestFirst = false
    var noMatches = "No matches"
    let options: [DropdownOption]
    let close: () -> Void
    @State private var query = ""
    @State private var cursor = 0
    @FocusState private var searching: Bool

    func rows(matching query: String) -> [DropdownOption] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return options }
        if bestFirst {
            let ranked = options.filter(\.searchable).compactMap { option in Self.rank(option.title, for: trimmed).map { ($0, option) } }
            return (0...2).flatMap { rank in ranked.filter { $0.0 == rank }.map(\.1) }
        }
        var found = options.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
        if let add, !found.contains(where: { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            found.append(DropdownOption("Use “\(trimmed)”", .plus) { add(trimmed) })
        }
        return found
    }

    /// 0 when the title starts with the query, 1 when a later word does, and 2 for any other match.
    private static func rank(_ title: String, for query: String) -> Int? {
        guard title.matchRange(of: query) != nil else { return nil }
        func starts(at index: String.Index) -> Bool {
            title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored], range: index..<title.endIndex) != nil
        }
        if starts(at: title.startIndex) { return 0 }
        return title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { starts(at: $0.startIndex) } ? 1 : 2
    }

    static func nextIndex(in choices: [DropdownOption], from cursor: Int, direction: Int) -> Int? {
        guard !choices.isEmpty else { return nil }
        for offset in 1...choices.count {
            let next = (cursor + direction * offset + choices.count) % choices.count
            if choices[next].enabled { return next }
        }
        return nil
    }

    /// The keyboard stays in the search field, so VoiceOver would not notice the highlighted row.
    private func announce(_ choices: [DropdownOption]) {
        let row = choices.indices.contains(cursor) ? choices[cursor] : nil
        AccessibilityNotification.Announcement(row.map { [$0.title, $0.hint].compactMap { $0 }.joined(separator: ", ") } ?? noMatches).post()
    }

    private func choose(_ row: DropdownOption) {
        guard row.enabled else { return }
        if !multiple { close() }
        row.action()
        if multiple { query = ""; searching = true }
    }

    var body: some View {
        let choices = rows(matching: query)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                GlyphIcon(.search).foregroundStyle(theme.muted)
                TextField(search, text: $query).textFieldStyle(.plain).focused($searching)
                    .accessibilityLabel(search)
                    .onSubmit { if choices.indices.contains(cursor) { choose(choices[cursor]) } }
                    .onChange(of: query) { _, _ in cursor = choices.firstIndex(where: \.enabled) ?? 0; announce(choices) }
            }.padding(8).background(theme.field, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            if choices.isEmpty {
                Text(query.isEmpty ? "No options available" : noMatches)
                    .foregroundStyle(theme.muted).padding(9)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(choices.indices, id: \.self) { index in
                                row(choices[index], index: index).id(index)
                            }
                        }
                    }.frame(height: CGFloat(min(8, choices.count)) * Theme.Size.control)
                        .onChange(of: cursor, initial: true) { _, i in proxy.scrollTo(i) }
                }
            }
            if multiple {
                Divider().overlay(theme.line)
                HStack {
                    Text("\(options.filter(\.selected).count) selected").foregroundStyle(theme.muted)
                    Spacer()
                    Button("Done", action: close).buttonStyle(.flat).foregroundStyle(theme.accentDeep)
                }.padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
        .font(Theme.font(.body)).foregroundStyle(theme.text).padding(7).frame(width: Theme.scaled(284))
        .tint(theme.accentDeep).preferredColorScheme(theme.isDark ? .dark : .light)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
        .onAppear {
            cursor = choices.firstIndex(where: { $0.selected && $0.enabled && $0.searchable }) ?? choices.firstIndex(where: \.enabled) ?? 0
            searching = true
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
            let direction = key.key == .downArrow ? 1 : -1
            if let next = Self.nextIndex(in: choices, from: cursor, direction: direction) { cursor = next; announce(choices) }
            return .handled
        }
        .onExitCommand(perform: close)
    }

    private func row(_ option: DropdownOption, index: Int) -> some View {
        Button { choose(option) } label: {
            HStack(spacing: 8) {
                if let image = option.image { Image(nsImage: image).accessibilityHidden(true) } else if let symbol = option.symbol {
                    GlyphIcon(symbol).frame(width: 16).foregroundStyle(option.selected ? theme.accentDeep : theme.muted)
                }
                Text(option.title).lineLimit(1)
                    .font(option.face.map { Font(Typo.font($0, Theme.TextSize.document.points) as CTFont) } ?? Theme.font(.body))
                Spacer(minLength: 4)
                if let hint = option.hint { ShortcutLabel(hint).font(Theme.font(.caption)).foregroundStyle(theme.muted).lineLimit(1).truncationMode(.middle) }
                if option.selected { GlyphIcon(.check).foregroundStyle(theme.accentDeep) }
            }.padding(.horizontal, 8).frame(height: Theme.Size.control)
                .background(cursor == index && option.enabled ? theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        }.buttonStyle(.flat).disabled(!option.enabled).opacity(option.enabled ? 1 : 0.5)
            .onHover { if $0 && option.enabled { cursor = index } }
            .accessibilityAddTraits(option.selected ? .isSelected : []).help(option.title)
    }
}
