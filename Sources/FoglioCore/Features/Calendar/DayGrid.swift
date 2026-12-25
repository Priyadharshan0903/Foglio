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
                // The current time takes the place of an hour it would touch.
                if current.map({ abs(y($0) - y(hour * 60)) >= Theme.scaled(17) }) ?? true {
                    Text(String(format: "%02d:00", hour)).font(Theme.font(.caption)).monospacedDigit().foregroundStyle(theme.muted)
                        .frame(height: Theme.scaled(14)).padding(.trailing, 9).offset(y: y(hour * 60) - Theme.scaled(7))
                }
            }
            if let current { currentTime(now).offset(y: y(current) - Theme.scaled(9)) }
        }
        .frame(width: gutter, alignment: .trailing).accessibilityHidden(true)
    }

    private func currentTime(_ now: Date) -> some View {
        HStack(spacing: 0) {
            Text(Clock.hhmm(now)).font(Theme.font(.caption, .semibold)).monospacedDigit().foregroundStyle(theme.isDark ? theme.bg : .white)
                .padding(.horizontal, 5).frame(height: Theme.scaled(18))
                .background(theme.attention, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            Rectangle().fill(theme.attention.opacity(leadIn)).frame(width: 4, height: 1)
        }.fixedSize()
    }

    /// How strong the line is that leads from the current time to today.
    private let leadIn = 0.35

    private func column(_ day: Date, now: Date) -> some View {
        let slots = EventSlot.slots(events, on: day), today = calendar.isDate(day, inSameDayAs: now)
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    Color.clear.frame(height: hourHeight).overlay(alignment: .top) { if hour > 0 { Rectangle().fill(theme.lineSoft).frame(height: 1) } }
                }
            }
            if day < calendar.startOfDay(for: now), days.contains(where: { calendar.isDate($0, inSameDayAs: now) }) {
                Rectangle().fill(theme.attention.opacity(leadIn)).frame(height: 1).offset(y: y(minute(now)) - 0.5).accessibilityHidden(true)
            }
            GeometryReader { geometry in
                let space = geometry.size.width - 7
                ForEach(slots) { slot in
                    let part = space / CGFloat(slot.columns)
                    let size = CGSize(width: max(0, part - 2), height: y(slot.end - slot.start) - 3)
                    EventButton(event: slot.event, actions: actions) { EventBlock(event: slot.event, mark: mark(slot.event), size: size) }
                        .frame(width: size.width, height: size.height)
                        .offset(x: 4 + part * CGFloat(slot.column), y: y(slot.start) + 2)
                }
            }
            if today {
                Rectangle().fill(theme.attention).frame(height: 1.5)
                    .overlay(alignment: .leading) { Circle().fill(theme.attention).frame(width: 7, height: 7).offset(x: -3) }
                    .offset(y: y(minute(now)) - 0.75).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 24 * hourHeight)
        .background(days.count == 1 ? .clear : today ? theme.accentSoft.opacity(0.28) : calendar.isDateInWeekend(day) ? theme.track : .clear)
        .overlay(alignment: .leading) { edge }
        .accessibilityElement(children: .contain).accessibilityLabel(CalendarPeriod.text(day, "EEEE d MMMM"))
    }
}
