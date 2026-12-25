import SwiftUI
import AppKit

/// The width of the time at the left of every row on Today, so meetings and
/// tasks line up in one column.
enum TodayColumn {
    static var time: CGFloat { Theme.scaled(56) }
}

/// A meeting in Today's timeline. The one under way or next is highlighted and
/// can be joined from the row.
struct TimelineEventRow: View {
    let event: DayEvent
    let mark: Mark
    let now: Date
    let highlighted: Bool
    let selected: Bool
    let actions: EventActions
    @Environment(\.theme) private var theme

    var body: some View {
        let past = event.end <= now
        HStack(spacing: 8) {
            EventButton(event: event, actions: actions) {
                HStack(spacing: 10) {
                    Text(Clock.hhmm(event.start)).font(Theme.font(.label, highlighted ? .semibold : .regular)).monospacedDigit()
                        .foregroundStyle(highlighted ? theme.accentDeep : theme.muted).frame(width: TodayColumn.time, alignment: .leading)
                    GlyphIcon(event.joinURL == nil ? .calendar : .video).foregroundStyle(mark.vivid(theme)).opacity(past ? 0.5 : 1)
                    Text(event.title).font(Theme.font(.body, past ? .regular : .medium)).foregroundStyle(past ? theme.muted : theme.text)
                        .lineLimit(1).layoutPriority(1)
                    if let place = event.placeName { Text(place).font(Theme.font(.label)).foregroundStyle(theme.muted).lineLimit(1) }
                    Spacer(minLength: 8)
                    Text(highlighted && !event.relative.isEmpty ? event.relative : DayEvent.span(Int(event.end.timeIntervalSince(event.start) / 60)))
                        .font(Theme.font(.label, highlighted ? .semibold : .regular)).monospacedDigit()
                        .foregroundStyle(highlighted ? (event.isSoon ? theme.attention : theme.accentDeep) : theme.muted).fixedSize()
                }.frame(height: Theme.Size.listRow).contentShape(Rectangle())
            }
            if highlighted, let url = event.joinURL {
                Button { NSWorkspace.shared.open(url) } label: { Label("Join", icon: .video) }.buttonStyle(.primaryAction).fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .background(highlighted ? theme.accentSoft : selected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .hoverHighlight(theme, cornerRadius: Theme.Radius.control, active: !highlighted && !selected)
    }
}

/// A line across the timeline at the current time.
struct NowLine: View {
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Text(Clock.hhmm(now)).font(Theme.font(.caption, .semibold)).monospacedDigit().foregroundStyle(theme.attention)
                .frame(width: TodayColumn.time + 10, alignment: .leading).padding(.leading, 10)
            Circle().fill(theme.attention).frame(width: 7, height: 7).padding(.leading, -3)
            Rectangle().fill(theme.attention).frame(height: 1)
        }
        .frame(height: Theme.scaled(18))
        .accessibilityElement(children: .ignore).accessibilityLabel("Now, \(Clock.hhmm(now))")
    }
}
