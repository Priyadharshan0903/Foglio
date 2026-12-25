import SwiftUI

/// One rendered (not being edited) block (Day Log.dc.html:209-271).
struct BlockView: View {
    let block: Block
    let theme: Theme
    /// This block's number when it's a numbered-list item — computed from its
    /// position by `Markdown.ordinals(of:)`, never stored on the block.
    var ordinal: Int?
    /// True when a task with this todo's label already exists.
    var alreadySent: Bool = false
    var onEdit: () -> Void
    var onToggleCheck: () -> Void
    var onSendToTasks: () -> Void
    var onOpenLink: (String) -> Void

    var body: some View {
        switch block {
        case .h1(let text):
            Text(text)
                .font(Theme.font(.title, .semibold))
                .kerning(-0.3)
                .foregroundStyle(theme.text)
                .padding(.top, 12).padding(.bottom, 5).padding(.horizontal, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onEdit)

        case .h2(let text):
            Text(text)
                .font(Theme.font(.heading, .semibold))
                .foregroundStyle(theme.text)
                .padding(.top, 10).padding(.bottom, 4).padding(.horizontal, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onEdit)

        case .paragraph(let text):
            paragraph(text)

        case .listItem(let text):
            item(marker: "—", text: text)

        case .orderedItem(let text):
            // Right-aligned in a fixed column so "9." and "10." keep their text
            // on the same left edge instead of stepping a character sideways.
            item(marker: "\(ordinal ?? 1).", text: text, markerWidth: 20)

        case .todo(let text, let checked):
            todo(text: text, checked: checked)

        case .code(let language, let text):
            code(language: language, text: text)

        case .table(let rows):
            table(rows)

        case .image(let alt, _):
            VStack(spacing: 5) {
                Text(alt.isEmpty ? "Image" : alt)
                    .font(Theme.font(.body))
                    .foregroundStyle(theme.muted)
                Text("Drop an image or paste a screenshot")
                    .font(Theme.font(.caption))
                    .foregroundStyle(theme.muted.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .padding(30)
            .background(theme.field)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(theme.line, lineWidth: 1.5)
            )
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: onEdit)

        case .divider:
            Rectangle()
                .fill(theme.line)
                .frame(height: 1)
                .padding(.vertical, 16).padding(.horizontal, 9)
                .contentShape(Rectangle())
                .onTapGesture(perform: onEdit)
        }
    }

    // MARK: - List items

    private func item(marker: String, text: String, markerWidth: CGFloat? = nil) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Text(marker)
                .foregroundStyle(theme.muted)
                .frame(width: markerWidth, alignment: .trailing)
            Text(text).foregroundStyle(theme.text)
        }
        .font(Theme.font(.document))
        .lineSpacing(9.5)
        .padding(.vertical, 4).padding(.horizontal, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
    }

    // MARK: - Paragraph with [[wiki links]]

    private func paragraph(_ text: String) -> some View {
        let spans = WikiLink.spans(in: text)
        return HStack(spacing: 0) {
            // A single concatenated Text can't carry per-span tap targets, so
            // links become their own views and the rest flows as text.
            WrappingSpans(spans: spans, theme: theme, onOpenLink: onOpenLink)
        }
        .font(Theme.font(.document))
        .lineSpacing(9.5)
        .padding(.vertical, 5).padding(.horizontal, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
    }

    // MARK: - Todo

    private func todo(text: String, checked: Bool) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Button(action: onToggleCheck) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(checked ? theme.ok : .clear)
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .strokeBorder(checked ? theme.ok : theme.muted, lineWidth: 1.5)
                    if checked {
                        Text("✓").font(Theme.symbol(.small, .bold)).foregroundStyle(theme.bg)
                    }
                }
                .frame(width: 16, height: 16)
            }
            .buttonStyle(.flat)
            .padding(.top, 3)

            StrikeText(
                text: text,
                struck: checked,
                font: Theme.font(.document),
                color: checked ? theme.muted : theme.text,
                strikeColor: theme.ok
            )
            .lineSpacing(8.4)
            .contentShape(Rectangle())
            .onTapGesture(perform: onEdit)

            Spacer(minLength: 8)

            Button(action: onSendToTasks) {
                Text(alreadySent ? "IN TASKS" : "→ TASK")
                    .font(Theme.font(.micro))
                    .kerning(0.6)
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .strokeBorder(theme.line, lineWidth: 1)
                    )
            }
            .buttonStyle(.flat)
            .disabled(alreadySent)
            .help(alreadySent ? "Already in the task lanes" : "Send to task lanes")
        }
        .padding(.vertical, 5).padding(.horizontal, 9)
    }

    // MARK: - Code

    private func code(language: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.uppercased())
                    .font(Theme.code(.micro))
                    .kerning(1.05)
                    .foregroundStyle(theme.muted)
                Spacer()
                Button("edit", action: onEdit)
                    .buttonStyle(.flat)
                    .font(Theme.font(.micro))
                    .foregroundStyle(theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.lineSoft).frame(height: 1)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 0) {
                        ForEach(Array(GoSyntax.tokenize(line).enumerated()), id: \.offset) { _, token in
                            Text(token.text)
                                .font(Theme.code(.body))
                                .foregroundStyle(color(for: token.role))
                                .fixedSize()
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 21, alignment: .leading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onEdit)
        }
        .background(theme.codeBg)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(theme.line, lineWidth: 1)
        )
        .padding(.vertical, 9)
    }

    private func color(for role: TokenRole) -> Color {
        switch role {
        case .comment: theme.muted
        case .string: theme.ok
        case .number: theme.clay
        case .keyword: theme.accentDeep
        case .identifier: theme.text
        case .punctuation: theme.muted
        }
    }

    // MARK: - Table

    private func table(_ rows: [[String]]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, cells in
                HStack(spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(Theme.font(.body, rowIndex == 0 ? .semibold : .regular))
                            .foregroundStyle(rowIndex == 0 ? theme.text : theme.muted)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background(rowIndex == 0 ? theme.field : theme.surface)
                .overlay(alignment: .top) {
                    if rowIndex > 0 {
                        Rectangle().fill(theme.lineSoft).frame(height: 1)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(theme.line, lineWidth: 1)
        )
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
    }
}

/// Lays paragraph spans out inline, making `[[links]]` tappable (:218).
private struct WrappingSpans: View {
    let spans: [NoteSpan]
    let theme: Theme
    let onOpenLink: (String) -> Void

    var body: some View {
        // Plain paragraphs are the overwhelmingly common case and must wrap
        // properly, so they stay a single Text. Only mixed content pays the
        // cost of splitting into separate views.
        if spans.count == 1, case .text(let only) = spans[0] {
            Text(only)
                .foregroundStyle(theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            FlowLayout(spacing: 0) {
                ForEach(Array(spans.enumerated()), id: \.offset) { _, span in
                    switch span {
                    case .text(let t):
                        ForEach(Array(t.split(separator: " ", omittingEmptySubsequences: false).enumerated()), id: \.offset) { i, word in
                            Text(i == 0 ? String(word) : " " + String(word))
                                .foregroundStyle(theme.text)
                        }
                    case .link(let target):
                        Text(target)
                            .foregroundStyle(theme.accentDeep)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(theme.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                            .onTapGesture { onOpenLink(target) }
                    }
                }
            }
        }
    }
}
