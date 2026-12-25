import SwiftUI

/// The meeting under way or the next one today, with what can be done about it.
struct NextMeeting: View {
    let event: DayEvent
    let mark: Mark
    let actions: EventActions
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 2).fill(mark.vivid(theme)).frame(width: 4)
            VStack(alignment: .leading, spacing: 14) {
                EventButton(event: event, actions: actions) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(event.title).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Text(event.relative).font(Theme.font(.label, .medium)).monospacedDigit().fixedSize()
                                .foregroundStyle(event.isSoon ? theme.attention : theme.muted)
                        }
                        Text(details).font(Theme.font(.body)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    }.contentShape(Rectangle())
                }
                HStack(spacing: 8) {
                    if let url = event.joinURL {
                        if event.isSoon {
                            Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }.buttonStyle(.primaryAction)
                        } else {
                            Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }.buttonStyle(.secondaryAction)
                        }
                    }
                    Button("Take notes") { actions.takeNotes(event) }.buttonStyle(.secondaryAction)
                    Button("Add follow-up") { actions.addFollowUp(event) }.buttonStyle(.secondaryAction)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).background(theme.card, in: shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
    }

    private var details: String {
        let guests = event.attendees.isEmpty ? nil : event.attendees.prefix(3).joined(separator: ", ")
            + (event.attendees.count > 3 ? " and \(event.attendees.count - 3) more" : "")
        return [event.time, event.placeName, guests].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Today's meetings in order, with a line at the current time.
struct TodaySchedule: View {
    let events: [DayEvent]
    let now: Date
    let mark: (DayEvent) -> Mark
    let actions: EventActions
    @Environment(\.theme) private var theme

    var body: some View {
        let next = events.firstIndex { $0.start > now } ?? events.count
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                if index == next { line }
                EventButton(event: event, actions: actions) { row(event) }
            }
            if next == events.count && !events.isEmpty { line }
        }.motion(value: next)
    }

    private func row(_ event: DayEvent) -> some View {
        let current = event.start <= now && event.end > now
        return HStack(alignment: .top, spacing: 10) {
            Text(Clock.hhmm(event.start)).font(Theme.font(.label)).foregroundStyle(theme.muted)
                .frame(width: Theme.scaled(38), alignment: .leading)
            RoundedRectangle(cornerRadius: 2).fill(mark(event).vivid(theme)).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(Theme.font(.body, .medium)).foregroundStyle(theme.text).lineLimit(2).multilineTextAlignment(.leading)
                Text(current ? "Until \(Clock.hhmm(event.end))" : DayEvent.span(Int(event.end.timeIntervalSince(event.start) / 60)))
                    .font(Theme.font(.label)).foregroundStyle(theme.muted)
            }
            Spacer(minLength: 0)
        }
        .monospacedDigit().padding(.horizontal, 8).padding(.vertical, 7).fixedSize(horizontal: false, vertical: true)
        .opacity(event.end <= now ? 0.55 : 1)
        .background(current ? mark(event).soft(theme).opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !current)
        // The text lines up with the headings; the highlight reaches past it.
        .padding(.horizontal, -8)
    }

    private var line: some View {
        HStack(spacing: 10) {
            Text(Clock.hhmm(now)).font(Theme.font(.label, .medium)).monospacedDigit().frame(width: Theme.scaled(38), alignment: .leading)
            Capsule().frame(height: 1)
        }.foregroundStyle(theme.attention).padding(.vertical, 3).accessibilityElement(children: .ignore).accessibilityLabel("Now, \(Clock.hhmm(now))")
    }
}
