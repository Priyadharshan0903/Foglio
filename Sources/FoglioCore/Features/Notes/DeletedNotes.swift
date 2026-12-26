import SwiftUI

struct DeletedNotesHeader: View {
    @Bindable var state: AppState
    let store: Store
    @State private var confirming = false
    @Environment(\.theme) private var theme

    var body: some View {
        let count = store.activeTrash().count
        let notes = count == 0 ? "No notes" : count == 1 ? "1 note" : "\(count) notes"
        PageHeader(title: "Recently deleted", subtitle: "\(notes) · kept for \(Store.trashRetentionDays) days") {
            Button { state.showingDeletedNotes = false } label: {
                GlyphIcon(.arrowLeft).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
            }.buttonStyle(.flat).help("Back to notes (Esc)").accessibilityLabel("Back to notes").padding(.leading, -6)
        } actions: {
            PageFilterField(state: state, placeholder: "Filter deleted notes", width: 200)
            Button { confirming = true } label: { Label("Delete all…", icon: .trash) }.buttonStyle(.secondaryAction).disabled(count == 0 || !state.search.isEmpty)
        }
        .overlay(alignment: .bottom) { PageLine() }
        .confirmationDialog(count == 1 ? "Delete 1 note for good?" : "Delete all \(count) notes for good?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { store.emptyTrash() }
        } message: {
            Text(store.isTeam ? "Shared notes are erased for everyone in the team. This can’t be undone." : "Their Markdown files are removed from this Mac. This can’t be undone.")
        }
    }
}

/// Deleted notes that can still be restored, and how long each has left.
struct DeletedNotes: View {
    @Bindable var state: AppState
    let store: Store
    @State private var deleting: Note?
    @Environment(\.theme) private var theme
    private var query: String { state.search.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        // Leaves out expired notes even when they are not yet removed from disk.
        let notes = store.activeTrash().filter { $0.matches(query) }
        ScrollView {
            if notes.isEmpty { empty.padding(.top, 120) } else {
                LazyVStack(spacing: 0) {
                    ForEach(notes) { note in
                        DeletedNoteRow(note: note, restore: { Motion.perform { store.restoreNote(id: note.id) } }, delete: { deleting = note })
                    }
                }.padding(.horizontal, Theme.Size.gutter - 10).padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog("Delete “\(deleting?.displayTitle ?? "")” for good?",
                            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { Motion.perform { store.deleteFromTrash(id: deleting.id) } } }
        } message: {
            Text(store.isTeam && deleting.map { !store.teamNotes.onlyHere.contains($0.id) } != false
                ? "It is erased for everyone in the team. This can’t be undone." : "Its Markdown file is removed from this Mac. This can’t be undone.")
        }
    }

    @ViewBuilder private var empty: some View {
        if query.isEmpty {
            EmptyMessage("No deleted notes", "Notes you delete are kept here for \(Store.trashRetentionDays) days.")
        } else {
            EmptyMessage("No matching notes", "Change or clear the filter to see more.") {
                Button("Clear filter") { state.search = "" }.buttonStyle(.secondaryAction)
            }
        }
    }
}

private struct DeletedNoteRow: View {
    let note: Note
    let restore: () -> Void
    let delete: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.displayTitle).font(Theme.font(.body, .medium)).foregroundStyle(theme.text)
                if !note.snippet.isEmpty { Text(note.snippet).font(Theme.font(.label)).foregroundStyle(theme.muted) }
                HStack(spacing: 4) {
                    GlyphIcon(.folder, .small)
                    Text(note.folder.label)
                    if let date = note.deletedAt { Text("· Deleted \(Self.day.string(from: date))") }
                }.font(Theme.font(.caption)).foregroundStyle(theme.muted).padding(.top, 2)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            timeLeft
            HStack(spacing: 6) {
                Button("Restore", action: restore).buttonStyle(.secondaryAction).help("Move it back to \(note.folder.label)")
                Button(action: delete) {
                    GlyphIcon(.trash).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
                }.buttonStyle(.flat).help("Delete for good…").accessibilityLabel("Delete \(note.displayTitle) for good")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, Theme.spaced(11))
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.lineSoft).frame(height: 1).padding(.horizontal, 10) }
        .contextMenu {
            Button("Restore", action: restore)
            Divider()
            Button("Delete for good…", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .contain)
    }

    /// Only the last day is marked, since that is when something has to be done.
    private var timeLeft: some View {
        let days = Store.trashDaysRemaining(note)
        return Text(days == 0 ? "Erased tonight" : days == 1 ? "1 day left" : "\(days) days left")
            .font(Theme.font(.label, days == 0 ? .medium : .regular)).monospacedDigit()
            .foregroundStyle(days == 0 ? theme.attention : theme.muted).fixedSize()
    }

    private static let day: DateFormatter = {
        let formatter = DateFormatter(); formatter.setLocalizedDateFormatFromTemplate("dMMM"); return formatter
    }()
}
