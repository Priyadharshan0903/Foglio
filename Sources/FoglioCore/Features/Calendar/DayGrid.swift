import SwiftUI

/// The hours of one day or a week, with the day names fixed above them.
struct DayGrid: View {
    let days: [Date]
    let events: [DayEvent]
    let mark: (DayEvent) -> Mark
    let actions: EventActions
    /// Changes when the current time should come back into view.
    let scrollRequests: Int
    @Environment(\.theme) private var theme
    @State private var width: CGFloat = 0

    private let calendar = CalendarPeriod.calendar
    private var hourHeight: CGFloat { Theme.scaled(56 * Appearance.current.spacing) }
    private var gutter: CGFloat { Theme.scaled(56) }
    private func y(_ minutes: Int) -> CGFloat { CGFloat(minutes) / 60 * hourHeight }

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                // As wide as the hours, which are narrower beside a permanent scroll bar.
                names(now: context.date).frame(width: width == 0 ? nil : width).frame(maxWidth: .infinity, alignment: .leading)
                PageLine()
                ScrollViewReader { scroller in
                    ScrollView {
                        HStack(alignment: .top, spacing: 0) {
                            hours(now: context.date)
                            ForEach(days, id: \.self) { day in column(day, now: context.date) }
                        }
                        .frame(height: 24 * hourHeight, alignment: .top)
                        .background(alignment: .top) { marks }
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
                    }
                    // After the first layout, before which there is nothing to scroll.
                    .task { show(scroller) }
                    .onChange(of: scrollRequests) { Motion.perform { show(scroller) } }
                    .onChange(of: days.count) { show(scroller) }
                }
            }
        }
    }

    /// Where to scroll for each hour, just above its line so its label is not cut off.
    private var marks: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { Text(verbatim: "").frame(maxWidth: .infinity).frame(height: $0 == 0 ? hourHeight - 10 : hourHeight).id($0) }
        }
    }

    /// Two hours before now, or the start of a working day on other dates.
    private func show(_ scroller: ScrollViewProxy) {
        let today = days.contains(where: calendar.isDateInToday)
        scroller.scrollTo(today ? max(0, calendar.component(.hour, from: Date()) - 2) : 8, anchor: .top)
    }

    private func names(now: Date) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { day in
                let today = calendar.isDate(day, inSameDayAs: now)
                HStack(spacing: 6) {
                    Text(CalendarPeriod.text(day, days.count == 1 ? "EEEE" : "EEE")).foregroundStyle(today ? theme.text : theme.muted)
                    Text(CalendarPeriod.text(day, "d")).monospacedDigit().foregroundStyle(today ? theme.onAccent : theme.text)
                        .padding(.horizontal, today ? 7 : 0).frame(height: Theme.scaled(22))
                        .background { if today { Capsule().fill(theme.accent) } }
                }
                .font(Theme.font(.body, .medium)).lineLimit(1)
                .frame(maxWidth: .infinity).frame(height: Theme.Size.listRow)
                .overlay(alignment: .leading) { edge }
                .accessibilityElement(children: .ignore).accessibilityLabel(CalendarPeriod.text(day, "EEEE d MMMM") + (today ? ", today" : ""))
                .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private var edge: some View { Rectangle().fill(theme.lineSoft).frame(width: 1) }

    private func minute(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }

    private func hours(now: Date) -> some View {
        let current = days.contains { calendar.isDate($0, inSameDayAs: now) } ? minute(now) : nil
        return ZStack(alignment: .topTrailing) {
            ForEach(1..<24, id: \.self) { hour in
                // The current time takes the place of an hour beside it.
                if current.map({ abs($0 - hour * 60) > 12 }) ?? true { label(String(format: "%02d:00", hour), theme.muted, at: hour * 60) }
            }
            if let current { label(Clock.hhmm(now), theme.attention, at: current) }
        }
        .frame(width: gutter).accessibilityHidden(true)
    }

    private func label(_ text: String, _ color: Color, at minutes: Int) -> some View {
        Text(text).font(Theme.font(.caption)).monospacedDigit().foregroundStyle(color)
            .frame(height: Theme.scaled(14)).padding(.trailing, 9).offset(y: y(minutes) - Theme.scaled(7))
    }

    private func column(_ day: Date, now: Date) -> some View {
        let slots = EventSlot.slots(events, on: day)
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    Color.clear.frame(height: hourHeight).overlay(alignment: .top) { if hour > 0 { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
                }
            }
            GeometryReader { geometry in
                let space = geometry.size.width - 7
                ForEach(slots) { slot in
                    let part = space / CGFloat(slot.columns), height = y(slot.end - slot.start) - 3
                    EventButton(event: slot.event, actions: actions) { EventBlock(event: slot.event, mark: mark(slot.event), height: height) }
                        .frame(width: max(0, part - 2), height: height)
                        .offset(x: 4 + part * CGFloat(slot.column), y: y(slot.start) + 2)
                }
            }
            if calendar.isDate(day, inSameDayAs: now) {
                Rectangle().fill(theme.attention).frame(height: 1.5)
                    .overlay(alignment: .leading) { Circle().fill(theme.attention).frame(width: 7, height: 7).offset(x: -3) }
                    .offset(y: y(minute(now)) - 0.75).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 24 * hourHeight)
        .background(calendar.isDateInWeekend(day) && days.count > 1 ? theme.track : .clear)
        .overlay(alignment: .leading) { edge }
        .accessibilityElement(children: .contain).accessibilityLabel(CalendarPeriod.text(day, "EEEE d MMMM"))
    }
}
