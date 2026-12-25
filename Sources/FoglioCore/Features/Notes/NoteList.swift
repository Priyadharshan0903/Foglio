import SwiftUI

/// The notes to choose from, by when they were last edited.
struct NoteList: View {
    @Bindable var state: AppState
    /// Newest first.
    let notes: [Note]
    let activeID: UUID?
    let folders: [Folder]
    let onMove: ([UUID], Folder) -> Void
    let onDelete: ([Note]) -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(NotePeriod.groups(notes), id: \.period) { group in
                        Text(group.period.label).font(Theme.font(.label, .medium)).foregroundStyle(theme.muted)
                            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                        ForEach(group.notes) { row($0, in: group.period) }
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 12)
                .motion(value: state.selectingNotes)
            }
            .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard !state.selectingNotes else { return .ignored }
                if let next = step(press.key == .upArrow ? -1 : 1) {
                    state.activeNoteId = next; state.activeBlock = nil
                    scroll.scrollTo(next)
                }
                return .handled
            }
            .onDeleteCommand {
                if state.selectingNotes {
                    let chosen = notes.filter { state.noteSelection.contains($0.id) }
                    if !chosen.isEmpty { onDelete(chosen) }
                } else if let note = notes.first(where: { $0.id == activeID }) {
                    onDelete([note])
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func step(_ steps: Int) -> UUID? {
        guard let index = notes.firstIndex(where: { $0.id == activeID }), notes.indices.contains(index + steps) else { return nil }
        return notes[index + steps].id
    }

    private func row(_ note: Note, in period: NotePeriod) -> some View {
        let ticked = state.noteSelection.contains(note.id)
        let highlighted = state.selectingNotes ? ticked : note.id == activeID
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return Button { choose(note) } label: {
            HStack(alignment: .top, spacing: 9) {
                if state.selectingNotes { TickMark(on: ticked).transition(.opacity) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(note.displayTitle).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                        Spacer(minLength: 0)
                        Text(period == .yesterday ? Clock.hhmm(note.updatedAt) : Relative.label(for: note.updatedAt)).font(Theme.font(.caption)).monospacedDigit()
                            .foregroundStyle(theme.muted).fixedSize()
                    }.lineLimit(1)
                    if !note.snippet.isEmpty {
                        Text(note.snippet).font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(2).lineSpacing(2)
                    }
                    if state.folderFilter == nil || note.pin != nil { context(note).padding(.top, 3) }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10).padding(.vertical, Theme.spaced(9)).frame(maxWidth: .infinity, alignment: .leading)
            .background(highlighted ? theme.selected : .clear, in: shape)
            .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !highlighted)
            .contentShape(shape)
        }
        .buttonStyle(.flat).id(note.id)
        .draggable(NoteDrag.payload(for: note, selection: state.noteSelection))
        .contextMenu { menu(note) }
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    /// Where the note is filed, and the task it is linked to.
    private func context(_ note: Note) -> some View {
        HStack(spacing: 10) {
            if state.folderFilter == nil { detail(.folder, note.folder.label).layoutPriority(1) }
            if let pin = note.pin { detail(.link, pin).accessibilityLabel("Linked to \(pin)") }
        }.lineLimit(1)
    }

    private func detail(_ icon: Glyph, _ text: String) -> some View {
        HStack(spacing: 4) {
            GlyphIcon(icon, .small)
            Text(text).font(Theme.font(.caption))
        }.foregroundStyle(theme.muted)
    }

    private func choose(_ note: Note) {
        focused = true
        guard !state.selectingNotes else { state.noteSelection.formSymmetricDifference([note.id]); return }
        state.activeNoteId = note.id
        // An empty note opens ready for its title.
        state.activeBlock = note.title.isEmpty && note.body.isEmpty ? 0 : nil
    }

    /// The whole selection when the note is part of it, otherwise only the note.
    private func targets(of note: Note) -> [Note] {
        state.noteSelection.contains(note.id) ? notes.filter { state.noteSelection.contains($0.id) } : [note]
    }

    @ViewBuilder private func menu(_ note: Note) -> some View {
        let targets = targets(of: note)
        Menu("Move to") {
            ForEach(folders) { folder in
                Button(folder.label) { onMove(targets.map(\.id), folder) }.disabled(targets.allSatisfy { $0.folder == folder })
            }
        }
        Button(state.selectingNotes ? "Stop selecting" : "Select…") {
            if state.selectingNotes { state.endNoteSelection() } else {
                state.selectingNotes = true; state.noteSelection = [note.id]
            }
        }
        Divider()
        Button(targets.count == 1 ? "Delete note…" : "Delete \(targets.count) notes…", role: .destructive) { onDelete(targets) }
    }
}

/// The box beside something that can be chosen along with others.
struct TickMark: View {
    let on: Bool
    @Environment(\.theme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small * 0.75, style: .continuous)
        ZStack {
            shape.fill(on ? theme.accent : .clear)
            shape.strokeBorder(on ? .clear : theme.muted, lineWidth: 1.5)
            if on { GlyphIcon(.check, .small).foregroundStyle(theme.onAccent) }
        }.frame(width: Theme.scaled(16), height: Theme.scaled(16))
    }
}

/// What a dragged note row carries.
///
/// A plain string rather than a custom `Transferable`: both ends are this app,
/// and a string drops harmlessly into anything else. Dragging a note that is
/// part of a selection brings the whole selection, which is what dragging one
/// of several highlighted things means everywhere else.
enum NoteDrag {
    static func payload(for note: Note, selection: Set<UUID>) -> String {
        let ids = selection.contains(note.id) ? Array(selection) : [note.id]
        return ids.map(\.uuidString).joined(separator: " ")
    }

    static func ids(from payload: String) -> [UUID] {
        payload.split(separator: " ").compactMap { UUID(uuidString: String($0)) }
    }
}

/// "14:20" today, "Yesterday", a weekday inside the last week, else "3 Aug".
enum Relative {
    static func label(for date: Date) -> String {
        let cal = Calendar.current
        let f = DateFormatter()
        if cal.isDateInToday(date) {
            f.dateFormat = "HH:mm"
        } else if cal.isDateInYesterday(date) {
            return "Yesterday"
        } else if let days = cal.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            f.dateFormat = "EEE"
        } else {
            f.dateFormat = "d MMM"
        }
        return f.string(from: date)
    }
}
