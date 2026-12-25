import SwiftUI
import AppKit

/// A meeting's details in the side panel, laid out like a task: a header, the
/// title with what can be done about it, then its properties in rows.
struct EventDetailPanel: View {
    let event: DayEvent
    let mark: Mark
    let actions: EventActions
    let onClose: () -> Void
    @Environment(\.theme) private var theme
    @State private var showsAllGuests = false
    /// Taken when the panel opens, so Esc closes it straight away.
    @FocusState private var focused: Bool
    private let guestPreview = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.title).font(Theme.font(.title, .medium)).foregroundStyle(theme.text)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        if !event.relative.isEmpty {
                            Text(event.relative).font(Theme.font(.label, .medium)).foregroundStyle(event.isSoon ? theme.attention : theme.accentDeep)
                        }
                    }
                    FlowLayout(spacing: 8, lineSpacing: 8) { buttons }
                    details
                }.padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(theme.raised)
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain).accessibilityLabel("Meeting \(event.title)")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(mark.vivid(theme)).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(event.calendar).lineLimit(1)
            Spacer(minLength: 8)
            Button(action: onClose) {
                GlyphIcon(.x).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.small)
            }.buttonStyle(.flat).help("Close (Esc)").accessibilityLabel("Close meeting details")
        }
        .font(Theme.font(.label)).foregroundStyle(theme.muted)
        .padding(.leading, 18).padding(.trailing, 14).frame(height: Theme.Size.bar + 4)
        .overlay(alignment: .bottom) { PageLine() }
    }

    @ViewBuilder private var buttons: some View {
        if let url = event.joinURL, !event.isPast {
            Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }.buttonStyle(.primaryAction)
        }
        Button { actions.takeNotes(event) } label: { Label("Take notes", icon: .fileText) }.buttonStyle(.secondaryAction)
        Button { actions.addFollowUp(event) } label: { Label("Add follow-up", icon: .plus) }.buttonStyle(.secondaryAction)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("When", .calendar) { value("\(CalendarPeriod.text(event.start, "EEEE d MMMM")) · \(event.time)") }
            if let place = event.place {
                row("Where", event.joinURL == nil ? .building : .video) {
                    if let url = event.joinURL {
                        Button { NSWorkspace.shared.open(url) } label: { Text(place).foregroundStyle(theme.accentDeep).multilineTextAlignment(.leading) }
                            .buttonStyle(.flat).help("Open link")
                            .contextMenu {
                                Button("Copy link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string) }
                            }
                    } else { value(place) }
                }
            }
            row("Length", .clock) { value(DayEvent.span(Int(event.end.timeIntervalSince(event.start) / 60))) }
            row("Calendar", .layers) {
                HStack(spacing: 7) {
                    Circle().fill(mark.vivid(theme)).frame(width: 8, height: 8)
                    value(event.calendar)
                }
            }
            if let host = event.host { row("Organizer", .user) { value(host) } }
            if !event.attendees.isEmpty { row("Guests", .users) { guests } }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).foregroundStyle(theme.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    /// The same rows as a task's properties.
    private func row<Content: View>(_ title: String, _ symbol: Glyph, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label(title, icon: symbol).font(Theme.font(.label)).foregroundStyle(theme.muted).frame(width: Theme.scaled(96), alignment: .leading)
            content().font(Theme.font(.body))
            Spacer(minLength: 0)
        }.frame(minHeight: Theme.Size.control).padding(.vertical, 2).accessibilityElement(children: .contain)
    }

    private var guests: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(Array((showsAllGuests ? event.attendees : Array(event.attendees.prefix(guestPreview))).enumerated()), id: \.offset) { _, name in
                    HStack(spacing: 6) {
                        AssigneeMark(name: name, size: Theme.scaled(20)).accessibilityHidden(true)
                        Text(name).font(Theme.font(.label)).foregroundStyle(theme.text).lineLimit(1)
                    }
                    .padding(.leading, 3).padding(.trailing, 9).padding(.vertical, 3)
                    .background(theme.track, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                }
            }
            if event.attendees.count > guestPreview {
                Button(showsAllGuests ? "Show fewer" : "\(event.attendees.count - guestPreview) more") { Motion.perform(Motion.fade) { showsAllGuests.toggle() } }
                    .buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
            }
        }
    }
}
