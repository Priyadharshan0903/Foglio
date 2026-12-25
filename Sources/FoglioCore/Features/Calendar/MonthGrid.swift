import SwiftUI

/// Whole weeks, with as many events in each day as fit.
struct MonthGrid: View {
    let period: CalendarPeriod
    let events: [DayEvent]
    let mark: (DayEvent) -> Mark
    let actions: EventActions
    let onShowDay: (Date) -> Void
    @Environment(\.theme) private var theme
    private let calendar = CalendarPeriod.calendar
    private var line: CGFloat { Theme.scaled(21) }
    private var top: CGFloat { Theme.scaled(30) }

    var body: some View {
        let days = period.days, weeks = days.count / 7
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(CalendarPeriod.text(day, "EEE")).font(Theme.font(.body, .medium)).foregroundStyle(theme.muted)
                        .frame(maxWidth: .infinity).frame(height: Theme.Size.listRow)
                }
            }.accessibilityHidden(true)
            GeometryReader { geometry in
                let height = geometry.size.height / CGFloat(weeks), room = Int((height - top - 4) / (line + 2))
                VStack(spacing: 0) {
                    ForEach(0..<weeks, id: \.self) { week in
                        HStack(spacing: 0) { ForEach(0..<7, id: \.self) { cell(days[week * 7 + $0], room: max(1, room), first: $0 == 0) } }
                            .frame(height: height).overlay(alignment: .top) { PageLine() }
                    }
                }
            }
        }
    }

    private func cell(_ day: Date, room: Int, first: Bool) -> some View {
        let today = calendar.isDateInToday(day), inMonth = period.isInMonth(day)
        let events = EventSlot.slots(events, on: day).map(\.event)
        // The last line says how many more there are.
        let shown = events.count > room ? room - 1 : events.count
        return VStack(alignment: .leading, spacing: 2) {
            Button { onShowDay(day) } label: {
                Text(CalendarPeriod.text(day, "d")).font(Theme.font(.label, .medium)).monospacedDigit()
                    .foregroundStyle(today ? theme.onAccent : inMonth ? theme.text : theme.muted)
                    .padding(.horizontal, 6).frame(minWidth: Theme.scaled(22)).frame(height: Theme.scaled(22))
                    .background { if today { Capsule().fill(theme.accent) } }
                    .hoverHighlight(theme, cornerRadius: Theme.Radius.small, active: !today)
            }
            .buttonStyle(.flat).help("Show this day").frame(height: top, alignment: .center)
            .accessibilityLabel(CalendarPeriod.text(day, "EEEE d MMMM") + (today ? ", today" : "") + (events.count == 1 ? ", 1 event" : ", \(events.count) events"))
            ForEach(events.prefix(shown)) { event in
                EventButton(event: event, actions: actions) { row(event) }
            }
            if shown < events.count {
                Button { onShowDay(day) } label: {
                    Text(shown == 0 ? "\(events.count) events" : "\(events.count - shown) more").font(Theme.font(.caption, .medium)).foregroundStyle(theme.muted).lineLimit(1)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading).frame(height: line)
                        .hoverHighlight(theme, cornerRadius: Theme.Radius.small)
                }.buttonStyle(.flat).help("Show this day")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(calendar.isDateInWeekend(day) ? theme.track : .clear)
        .opacity(inMonth ? 1 : 0.6)
        .overlay(alignment: .leading) { if !first { Rectangle().fill(theme.lineSoft).frame(width: 1) } }
        .contentShape(Rectangle()).onTapGesture(count: 2) { onShowDay(day) }
        .accessibilityElement(children: .contain)
    }

    private func row(_ event: DayEvent) -> some View {
        let mark = mark(event)
        return HStack(spacing: 5) {
            Text(event.title).font(Theme.font(.caption, .medium))
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                Text(Clock.hhmm(event.start)).font(Theme.font(.caption)).monospacedDigit().fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }.layoutPriority(-1)
        }
        .lineLimit(1).foregroundStyle(mark.color(theme)).padding(.horizontal, 6).frame(height: line)
        .background(mark.soft(theme), in: RoundedRectangle(cornerRadius: Theme.Radius.small * 0.7))
        .opacity(event.isPast ? 0.7 : 1).contentShape(Rectangle())
    }
}
