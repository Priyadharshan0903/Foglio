import SwiftUI
import AppKit

/// A meeting's details, with what can be done about it.
struct EventDetailSheet: View {
    let event: DayEvent
    let mark: Mark
    let theme: Theme
    let actions: EventActions
    @Environment(\.dismiss) private var dismiss
    @State private var showsAllGuests = false
    private let guestPreview = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // Long guest lists scroll instead of growing past the screen.
            ViewThatFits(in: .vertical) {
                details
                ScrollView { details }
            }.frame(maxHeight: Theme.scaled(420), alignment: .top)
            PageLine()
            footer
        }
        .frame(width: Theme.scaled(500)).environment(\.theme, theme)
        .background(theme.bg).tint(theme.accentDeep).preferredColorScheme(theme.isDark ? .dark : .light)
        .onExitCommand { dismiss() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(mark.vivid(theme)).frame(width: 4)
            VStack(alignment: .leading, spacing: 5) {
                Text(event.title).font(Theme.font(.title, .medium)).foregroundStyle(theme.text)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) {
                    Text("\(CalendarPeriod.text(event.start, "EEEE d MMMM")) · \(event.time)").foregroundStyle(theme.muted)
                    if !event.relative.isEmpty { Text(event.relative).foregroundStyle(soon ? theme.attention : theme.muted) }
                }.font(Theme.font(.body)).monospacedDigit()
            }
            Spacer(minLength: 8)
            Button { dismiss() } label: {
                GlyphIcon(.x).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
            }.buttonStyle(.flat).help("Close (Esc)").accessibilityLabel("Close")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 22).padding(.trailing, 14).padding(.top, 20).padding(.bottom, 6)
    }

    /// Under way, or about to start.
    private var soon: Bool { !event.isPast && event.start.timeIntervalSinceNow < 10 * 60 }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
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
            row("Calendar", .calendar) {
                HStack(spacing: 7) {
                    Circle().fill(mark.vivid(theme)).frame(width: 8, height: 8)
                    value(event.calendar)
                }
            }
            if let host = event.host { row("Organizer", .user) { value(host) } }
            if !event.attendees.isEmpty { row("Guests", .users) { guests } }
        }.padding(.horizontal, 22).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ text: String) -> some View {
        Text(text).foregroundStyle(theme.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func row<Content: View>(_ title: String, _ symbol: Glyph, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label(title, icon: symbol).font(Theme.font(.label)).foregroundStyle(theme.muted).frame(width: Theme.scaled(104), alignment: .leading)
            content().font(Theme.font(.body))
            Spacer(minLength: 0)
        }.padding(.vertical, 7).accessibilityElement(children: .contain)
    }

    private var guests: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(Array((showsAllGuests ? event.attendees : Array(event.attendees.prefix(guestPreview))).enumerated()), id: \.offset) { _, name in
                    HStack(spacing: 6) {
                        AssigneeMark(name: name, size: Theme.scaled(20)).accessibilityHidden(true)
                        Text(name).font(Theme.font(.label)).foregroundStyle(theme.text).lineLimit(1)
                    }
                    .padding(.leading, 3).padding(.trailing, 9).padding(.vertical, 3).background(theme.track, in: Capsule())
                }
            }
            if event.attendees.count > guestPreview {
                Button(showsAllGuests ? "Show fewer" : "\(event.attendees.count - guestPreview) more") { Motion.perform(Motion.fade) { showsAllGuests.toggle() } }
                    .buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Add follow-up") { dismiss(); actions.addFollowUp(event) }.buttonStyle(.secondaryAction)
            if let url = event.joinURL, !event.isPast {
                Button("Take notes") { dismiss(); actions.takeNotes(event) }.buttonStyle(.secondaryAction)
                Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }.buttonStyle(.primaryAction)
            } else {
                Button("Take notes") { dismiss(); actions.takeNotes(event) }.buttonStyle(.primaryAction)
            }
        }.padding(.horizontal, 16).frame(height: Theme.scaled(56))
    }
}
