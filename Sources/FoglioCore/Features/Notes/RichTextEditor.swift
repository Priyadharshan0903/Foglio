import SwiftUI
import AppKit

/// Shared by Notes and task descriptions, including selection formatting.
struct RichTextEditor: View {
    let id: UUID
    @Binding var markdown: String
    @Bindable var controller: NoteEditorController
    let theme: Theme
    let baseURL: URL
    var placeholder = "Start writing…"
    var requestFocus = false
    var accessibilityName = "Note text"
    /// Space beside the text.
    var inset: CGFloat = 28
    /// Off where the page has its own undo and redo buttons.
    var showsHistory = true
    /// Puts the formatting tools on a floating strip under the text.
    var toolbarBelow = false
    /// Grows with the text instead of scrolling. Longer text is cut off at
    /// this height under a fade until Show more opens it in full.
    var collapsedHeight: CGFloat? = nil
    /// The ground under the text, which the fade blends into.
    var ground: Color? = nil
    var onBlur: () -> Void = {}
    var onFocus: (Bool) -> Void = { _ in }

    @State private var textHeight: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            if !toolbarBelow { toolbar }
            ZStack(alignment: .topLeading) {
                ContinuousNoteEditor(noteID: id, markdown: markdown, color: NSColor(theme.text),
                                     checklistAccent: NSColor(theme.accent), checklistInk: NSColor(theme.onAccent),
                                     checklistOutline: NSColor(theme.muted), controller: controller,
                                     requestFocus: requestFocus, onChange: { markdown = $0 }, onBlur: onBlur, onFocus: onFocus,
                                     attachmentBaseURL: baseURL, accessibilityName: accessibilityName,
                                     linkColor: NSColor(theme.accentDeep), codeBackground: NSColor(theme.codeBg), inset: inset,
                                     scrolls: collapsedHeight == nil, onHeight: { textHeight = $0 })
                if markdown.isEmpty {
                    Text(placeholder).font(Theme.font(.document)).foregroundStyle(theme.muted)
                        .padding(.horizontal, inset).padding(.top, min(20, inset)).allowsHitTesting(false)
                }
            }
            .frame(height: collapsedHeight.map { expanded && overflows ? textHeight + Theme.scaled(32) : $0 })
            .overlay(alignment: .bottom) { if collapsedHeight != nil && overflows { lengthToggle } }
            .onChange(of: id) { expanded = false }
            .onChange(of: textHeight) {
                // Typing past the cut-off opens the text so the caret stays in view.
                if overflows, !expanded, let view = controller.textView, view.window?.firstResponder === view { expanded = true }
            }
            .overlay(alignment: .topLeading) {
                GeometryReader { geometry in
                    Color.clear.frame(width: 1, height: 1)
                        .dropdown(isPresented: $controller.slashRequested) {
                            DropdownPanel(title: "Insert", theme: theme, search: "Find a command",
                                          options: EditorCommand.allCases.map { command in
                                command.option { controller.textView?.chooseSlashCommand(command) }
                            }, close: { controller.slashRequested = false })
                        }
                        .position(x: min(max(1, controller.slashPosition.x), geometry.size.width),
                                  y: min(max(1, controller.slashPosition.y), geometry.size.height))
                }
                if controller.hasSelection && controller.selectionPoint.y >= 42
                    && ![.codeBlock, .literal].contains(controller.selectedStyle) {
                    GeometryReader { geometry in
                        InlineFormatBar(controller: controller, theme: theme)
                            .padding(5).fixedSize().glassPanel(theme, cornerRadius: Theme.Radius.card)
                            .offset(x: max(8, min(controller.selectionPoint.x - 105, geometry.size.width - 218)),
                                    y: max(4, min(controller.selectionPoint.y - 40, geometry.size.height - 38)))
                    }
                }
            }
            if toolbarBelow {
                toolbar.overlay(alignment: .top) {
                    LinearGradient(colors: [theme.page.opacity(0), theme.page], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade).offset(y: -Self.fade).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .tint(theme.accentDeep)
        .alert("Couldn't attach file", isPresented: Binding(get: { controller.errorMessage != nil }, set: { if !$0 { controller.errorMessage = nil } })) {
            Button("OK") { controller.errorMessage = nil }
        } message: { Text(controller.errorMessage ?? "") }
    }

    /// The text fades out over this distance above a strip below it.
    private static let fade: CGFloat = 20

    private var overflows: Bool { collapsedHeight.map { textHeight > $0 + 1 } ?? false }

    private var lengthToggle: some View {
        VStack(spacing: 0) {
            if !expanded {
                LinearGradient(colors: [(ground ?? theme.page).opacity(0), ground ?? theme.page], startPoint: .top, endPoint: .bottom)
                    .frame(height: Theme.scaled(56)).allowsHitTesting(false).accessibilityHidden(true)
            }
            Button {
                Motion.perform { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(expanded ? "Show less" : "Show more")
                    GlyphIcon(expanded ? .chevronUp : .chevronDown, .small)
                }
                .font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
                .padding(.horizontal, 10).frame(height: Theme.scaled(24))
                .hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }
            .buttonStyle(.flat).padding(.bottom, 8)
            .frame(maxWidth: .infinity).background(expanded ? Color.clear : ground ?? theme.page)
            .accessibilityLabel(expanded ? "Show less of the description" : "Show the whole description")
        }
    }

    private var toolbar: some View {
        RichEditorToolbar(controller: controller, theme: theme, inset: inset - 8, showsHistory: showsHistory, floating: toolbarBelow)
    }
}

struct RichEditorToolbar: View {
    @Bindable var controller: NoteEditorController
    let theme: Theme
    var inset: CGFloat = 24
    var showsHistory = true
    var floating = false
    @State private var linkLabel = ""
    @State private var linkURL = ""
    private enum LinkField { case label, url }
    @FocusState private var linkFocus: LinkField?

    @State private var copied = false

    var body: some View {
        if floating {
            tools.padding(4).glassPanel(theme, cornerRadius: Theme.Radius.card)
                .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 14).frame(maxWidth: .infinity)
        } else {
            tools.padding(.horizontal, inset).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1) }
        }
    }

    private var tools: some View {
        FlowLayout(spacing: 2, lineSpacing: 4) {
            if controller.selectedStyle == .codeBlock {
                codeTools
            } else {
                proseTools
            }
            if showsHistory { separator; HistoryButtons(controller: controller, theme: theme) }
        }
        .dropdown(isPresented: $controller.linkRequested) {
            VStack(alignment: .leading, spacing: 10) {
                Text(controller.textView?.currentLink == nil ? "Insert link" : "Edit link").font(Theme.font(.heading, .semibold))
                TextField("Link text", text: $linkLabel).focused($linkFocus, equals: .label).inputField(focused: linkFocus == .label)
                TextField("https://…", text: $linkURL).focused($linkFocus, equals: .url).inputField(focused: linkFocus == .url).onSubmit(applyLink)
                HStack {
                    Button("Remove link") { controller.textView?.removeLink(); controller.linkRequested = false }
                        .buttonStyle(.flat).foregroundStyle(theme.muted).disabled(!controller.hasSelection && controller.textView?.currentLink == nil)
                    Spacer()
                    Button(controller.textView?.currentLink == nil ? "Insert" : "Save", action: applyLink).buttonStyle(.primaryAction).disabled(InlineMarkdown.safeURL(linkURL) == nil)
                }
            }
            .font(Theme.font(.label)).foregroundStyle(theme.text).padding(16).frame(width: Theme.scaled(320))
            .preferredColorScheme(theme.isDark ? .dark : .light)
            .onAppear {
                let link = controller.textView?.currentLink
                linkLabel = link?.label ?? controller.selectedText; linkURL = link?.target ?? ""; linkFocus = .url
            }
        }
    }

    private var separator: some View {
        Rectangle().fill(theme.line).frame(width: 1).frame(minHeight: 0, idealHeight: 16, maxHeight: 16).padding(.horizontal, 3)
            .layoutValue(key: FlowLayout.IsSeparator.self, value: true)
    }

    private func commands(_ items: [EditorCommand]) -> [DropdownOption] {
        items.map { command in
            command.option(selected: command.style == controller.selectedStyle) { controller.insert(command) }
        }
    }

    @ViewBuilder private var proseTools: some View {
        let table = controller.selectedStyle == .table
        if table {
            ThemedDropdown(title: "Edit table", theme: theme, value: "Table", symbol: .table, options: [
                DropdownOption("Add row", .plus) { controller.textView?.editTable(.addRow) },
                DropdownOption("Add column", .plus) { controller.textView?.editTable(.addColumn) },
                DropdownOption("Delete row", .minus, enabled: controller.canDeleteTableRow) { controller.textView?.editTable(.deleteRow) },
                DropdownOption("Delete column", .minus, enabled: controller.canDeleteTableColumn) { controller.textView?.editTable(.deleteColumn) },
                DropdownOption("Convert to text", .alignLeft) { controller.textView?.editTable(.remove) }
            ])
        } else {
            ThemedDropdown(title: "Text style", theme: theme, value: styleLabel, symbol: .type,
                           options: commands([.body, .heading1, .heading2, .heading3, .heading4, .quote, .clearFormatting]))
        }
        separator
        InlineFormatBar(controller: controller, theme: theme)
        separator
        if !table {
            ThemedDropdown(title: "Lists", theme: theme, symbol: .list,
                           options: commands([.bullet, .numbered, .checklist]) + [
                DropdownOption("Nest item", .listIndentIncrease, enabled: controller.selectedStyle.isList, hint: "⇥") { controller.textView?.nestSelection(by: 1) },
                DropdownOption("Unnest item", .listIndentDecrease, enabled: controller.selectedStyle.isList, hint: "⇧⇥") { controller.textView?.nestSelection(by: -1) },
                DropdownOption("Move line up", .arrowUp, hint: "⌃⌘↑") { controller.textView?.moveLines(up: true) },
                DropdownOption("Move line down", .arrowDown, hint: "⌃⌘↓") { controller.textView?.moveLines(up: false) },
                DropdownOption("Toggle checkmark", .circleCheck, enabled: controller.selectedStyle == .checklist,
                               hint: "⌘↩") { controller.toggleChecklist() },
                DropdownOption("Remove list", .minus, enabled: [.bullet, .numbered, .checklist].contains(controller.selectedStyle)) {
                    controller.format(.body)
                }
            ])
            tool(.listChecks, help: "Checklist (⇧⌘7)") { controller.insert(.checklist) }
        }
        tool(.paperclip, help: "Attach a file or image (⇧⌘U)") { controller.insert(.attachment) }
        ThemedDropdown(title: "Insert", theme: theme, symbol: .circlePlus,
                       options: commands(table ? [.date, .attachment, .emoji, .copyMarkdown]
                                         : [.quote, .codeBlock, .divider, .table, .date, .attachment, .emoji, .copyMarkdown]))
    }

    @ViewBuilder private var codeTools: some View {
        ThemedDropdown(title: "Code language", theme: theme, value: CodeBlock.label(controller.codeLanguage),
                       symbol: .terminal, search: "Find a language",
                       options: CodeBlock.languages.map { language in
            DropdownOption(CodeBlock.label(language), selected: language == controller.codeLanguage) {
                controller.textView?.setCodeLanguage(language)
            }
        })
        separator
        Button {
            guard let text = controller.textView?.currentCode?.text else { return }
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(text, forType: .string)
        } label: {
            Label(copied ? "Copied" : "Copy code", icon: copied ? .check : .copy)
                .frame(width: Theme.scaled(90), height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
        }.buttonStyle(.flat).font(Theme.font(.label)).foregroundStyle(theme.text)
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .milliseconds(1400))
                if !Task.isCancelled { copied = false }
            }.onDisappear { copied = false }
        Button { controller.textView?.leaveCodeBlock() } label: {
            Label("Exit code", icon: .cornerDownRight)
                .padding(.horizontal, 7).frame(height: Theme.Size.control).hoverHighlight(theme, cornerRadius: Theme.Radius.small)
        }.buttonStyle(.flat).font(Theme.font(.label)).foregroundStyle(theme.text)
    }
    private var styleLabel: String {
        switch controller.selectedStyle {
        case .title: "Heading 1"
        case .heading: "Heading 2"
        case .heading3: "Heading 3"
        case .heading4: "Heading 4"
        case .quote: "Quote"
        default: "Text"
        }
    }
    private func applyLink() {
        guard InlineMarkdown.safeURL(linkURL) != nil else { return }
        if let link = controller.textView?.currentLink { controller.textView?.setSelectedRange(link.range) }
        controller.link(label: linkLabel, url: linkURL)
        controller.linkRequested = false
    }
    private func tool(_ symbol: Glyph, help: String, action: @escaping () -> Void) -> some View {
        EditorTool(symbol: symbol, help: help, theme: theme, action: action)
    }
}

private struct EditorTool: View {
    let symbol: Glyph
    let help: String
    let theme: Theme
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            GlyphIcon(symbol)
                .foregroundStyle(enabled ? theme.text : theme.muted.opacity(0.5))
                .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small, active: enabled)
        }.buttonStyle(.flat).help(help).accessibilityLabel(help).disabled(!enabled)
    }
}

struct HistoryButtons: View {
    let controller: NoteEditorController
    let theme: Theme
    var body: some View {
        HStack(spacing: 2) {
            EditorTool(symbol: .undo, help: "Undo (⌘Z)", theme: theme, enabled: controller.canUndo) { controller.undo() }
            EditorTool(symbol: .redo, help: "Redo (⇧⌘Z)", theme: theme, enabled: controller.canRedo) { controller.redo() }
        }
    }
}

struct InlineFormatBar: View {
    @Bindable var controller: NoteEditorController
    let theme: Theme
    var body: some View {
        HStack(spacing: 2) {
            ForEach(InlineFormat.allCases, id: \.self) { format in
                let active = controller.selectedFormats.contains(format)
                Button { controller.toggle(format) } label: {
                    GlyphIcon(format.symbol)
                        .foregroundStyle(active ? theme.accentDeep : theme.text)
                        .iconButtonFrame().background(active ? theme.accentSoft : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small)).hoverHighlight(theme, cornerRadius: Theme.Radius.small, active: !active)
                }.buttonStyle(.flat).help("\(format.label) (\(format.shortcut))").accessibilityLabel(format.label)
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
            Button { controller.linkRequested = true } label: {
                GlyphIcon(.link).foregroundStyle(theme.text)
                    .iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help("Link (⌘K)").accessibilityLabel("Insert link")
        }
        .disabled([.codeBlock, .literal].contains(controller.selectedStyle))
    }
}

private extension EditorCommand {
    var style: NoteStyle? {
        switch self {
        case .body: .body
        case .heading1: .title
        case .heading2: .heading
        case .heading3: .heading3
        case .heading4: .heading4
        case .bullet: .bullet
        case .numbered: .numbered
        case .checklist: .checklist
        case .quote: .quote
        default: nil
        }
    }

    func option(selected: Bool = false, action: @escaping () -> Void) -> DropdownOption {
        let symbol: Glyph
        var hint: String?
        switch self {
        case .body: symbol = .alignLeft; hint = "⌥⌘0"
        case .heading1: symbol = .heading; hint = "⌥⌘1"
        case .heading2: symbol = .heading; hint = "⌥⌘2"
        case .heading3: symbol = .heading; hint = "⌥⌘3"
        case .heading4: symbol = .heading; hint = "⌥⌘4"
        case .bullet: symbol = .list; hint = "⇧⌘8"
        case .numbered: symbol = .listOrdered; hint = "⇧⌘9"
        case .checklist: symbol = .listChecks; hint = "⇧⌘7"
        case .quote: symbol = .quote
        case .codeBlock: symbol = .terminal; hint = "⇧⌘\\"
        case .divider: symbol = .minus
        case .table: symbol = .table
        case .link: symbol = .link; hint = "⌘K"
        case .date: symbol = .calendar
        case .attachment: symbol = .paperclip; hint = "⇧⌘U"
        case .emoji: symbol = .smile
        case .copyMarkdown: symbol = .copy
        case .clearFormatting: symbol = .removeFormatting; hint = "⌘\\"
        }
        return DropdownOption(label, symbol, selected: selected, hint: hint, action: action)
    }
}
