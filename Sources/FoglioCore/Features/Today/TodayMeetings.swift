import SwiftUI

/// The meeting under way or the next one today, with what can be done about it.
struct NextMeeting: View {
    let event: DayEvent
    let mark: Mark
    let actions: EventActions
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 2).fill(mark.vivid(theme)).frame(width: 4)
            // Long titles and narrow windows move the buttons below the text.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    summary.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) { followUps; join }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 14) {
                    summary
                    HStack(spacing: 8) { join; followUps }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).todayCard(theme)
    }

    private var summary: some View {
        EventButton(event: event, actions: actions) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(event.title).font(Theme.font(.heading, .semibold)).foregroundStyle(theme.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    TaskChip(text: event.relative, color: event.isSoon ? theme.attention : theme.accentDeep).fixedSize()
                }
                Text(details).font(Theme.font(.body)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
            }.contentShape(Rectangle())
        }
    }

    @ViewBuilder private var join: some View {
        if let url = event.joinURL {
            Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }.buttonStyle(.primaryAction)
        }
    }

    @ViewBuilder private var followUps: some View {
        Button("Take notes") { actions.takeNotes(event) }.buttonStyle(.secondaryAction)
        Button("Add follow-up") { actions.addFollowUp(event) }.buttonStyle(.secondaryAction)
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

    /// The meetings under way, or the next one when nothing is on.
    static func highlighted(_ events: [DayEvent], now: Date) -> Set<String> {
        let current = events.filter { $0.start <= now && $0.end > now }
        let shown = current.isEmpty ? events.filter { $0.start > now }.min { $0.start < $1.start }.map { [$0] } ?? [] : current
        return Set(shown.map(\.id))
    }

    var body: some View {
        let next = events.firstIndex { $0.start > now } ?? events.count
        let highlighted = Self.highlighted(events, now: now)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                if index == next { line }
                EventButton(event: event, actions: actions) { row(event, highlighted: highlighted.contains(event.id)) }
            }
            if next == events.count && !events.isEmpty { line }
        }.motion(value: next)
    }

    private func row(_ event: DayEvent, highlighted: Bool) -> some View {
        let current = event.start <= now && event.end > now, past = event.end <= now
        return HStack(alignment: .top, spacing: 10) {
            Text(Clock.hhmm(event.start)).font(Theme.font(.label, highlighted ? .medium : .regular))
                .foregroundStyle(highlighted ? theme.text : theme.muted).frame(width: Theme.scaled(38), alignment: .leading)
            RoundedRectangle(cornerRadius: 2).fill(mark(event).vivid(theme)).frame(width: 3).opacity(past ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(Theme.font(.body, past ? .regular : .medium)).foregroundStyle(past ? theme.muted : theme.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(current ? "Until \(Clock.hhmm(event.end))" : DayEvent.span(Int(event.end.timeIntervalSince(event.start) / 60)))
                    .font(Theme.font(.label)).foregroundStyle(theme.muted)
            }
            Spacer(minLength: 0)
        }
        .monospacedDigit().padding(.horizontal, 8).padding(.vertical, highlighted ? 9 : 7).fixedSize(horizontal: false, vertical: true)
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        .background { if highlighted { Color.clear.todayCard(theme, fill: theme.raised, cornerRadius: Theme.Radius.control) } }
        // The text lines up with the headings; the highlight reaches past it.
        .padding(.horizontal, -8).padding(.vertical, highlighted ? 4 : 0)
    }

    private var line: some View {
        let ground = Shade.hex(theme.attention), ink: UInt32 = Shade.contrast(0xFFFFFF, ground) >= 4.5 ? 0xFFFFFF : 0x14161A
        return HStack(spacing: 0) {
            Text(Clock.hhmm(now)).font(Theme.font(.caption, .semibold)).monospacedDigit().foregroundStyle(Color(hex: ink)).fixedSize()
                .padding(.horizontal, 6).frame(height: Theme.scaled(18)).background(theme.attention, in: Capsule())
            Rectangle().fill(theme.attention).frame(height: 1)
        }
        .padding(.leading, -6).padding(.vertical, 3)
        .accessibilityElement(children: .ignore).accessibilityLabel("Now, \(Clock.hhmm(now))")
    }
}

extension View {
    /// The raised surface of everything on Today that can be opened.
    func todayCard(_ theme: Theme, fill: Color? = nil, cornerRadius: CGFloat = Theme.Radius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return clipShape(shape)
            .background { shape.fill(fill ?? theme.card).shadow(color: .black.opacity(Appearance.current.shadows ? 0.06 : 0), radius: 1.5, y: 1) }
            .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
    }
}
