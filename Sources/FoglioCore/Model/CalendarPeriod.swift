import Foundation

enum CalendarScope: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// The dates the calendar page shows.
struct CalendarPeriod: Equatable {
    var scope: CalendarScope
    var date: Date

    /// Weeks start on Monday, as work weeks are read.
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }
    private var calendar: Calendar { Self.calendar }
    private var month: DateInterval { calendar.dateInterval(of: .month, for: date)! }

    /// What to load. A day loads its week, so moving to the next day is instant.
    var range: DateInterval {
        guard scope == .month else { return CalendarSource.week(containing: date) }
        return DateInterval(start: CalendarSource.week(containing: month.start).start,
                            end: CalendarSource.week(containing: calendar.date(byAdding: .day, value: -1, to: month.end)!).end)
    }

    var days: [Date] {
        if scope == .day { return [calendar.startOfDay(for: date)] }
        let range = range, count = calendar.dateComponents([.day], from: range.start, to: range.end).day!
        return (0..<count).map { calendar.date(byAdding: .day, value: $0, to: range.start)! }
    }

    func contains(_ date: Date) -> Bool {
        scope == .month ? month.start <= date && date < month.end : days.contains { calendar.isDate($0, inSameDayAs: date) }
    }

    /// The rule of the day columns, so an event past midnight counts on both days.
    func overlaps(_ event: DayEvent) -> Bool {
        let shown = scope == .month ? month : DateInterval(start: days[0], end: calendar.date(byAdding: .day, value: 1, to: days[days.count - 1])!)
        return event.start < shown.end && (event.start >= shown.start || event.end > shown.start)
    }

    func isInMonth(_ day: Date) -> Bool { calendar.isDate(day, equalTo: date, toGranularity: .month) }

    func moved(by steps: Int) -> CalendarPeriod {
        let unit: Calendar.Component = switch scope { case .day: .day; case .week: .weekOfYear; case .month: .month }
        // From the first of the month, so the 31st does not get stuck on shorter months.
        let start = scope == .month ? month.start : date
        return CalendarPeriod(scope: scope, date: calendar.date(byAdding: unit, value: steps, to: start)!)
    }

    var title: String {
        guard scope == .week, let first = days.first, let last = days.last, !calendar.isDate(first, equalTo: last, toGranularity: .month) else {
            return Self.text(date, scope == .day ? "EEEE, d MMMM" : "MMMM yyyy")
        }
        let sameYear = calendar.isDate(first, equalTo: last, toGranularity: .year)
        return "\(Self.text(first, sameYear ? "MMM" : "MMM yyyy")) – \(Self.text(last, "MMM yyyy"))"
    }

    /// Shown on the button that picks a date.
    var label: String {
        guard scope == .week, let first = days.first, let last = days.last else { return Self.text(date, scope == .day ? "d MMM yyyy" : "MMM yyyy") }
        let sameMonth = calendar.isDate(first, equalTo: last, toGranularity: .month)
        return "\(Self.text(first, sameMonth ? "d" : "d MMM"))–\(Self.text(last, "d MMM"))"
    }

    /// Views ask for the same few formats on every redraw.
    nonisolated(unsafe) private static let formatters = NSCache<NSString, DateFormatter>()

    static func text(_ date: Date, _ format: String) -> String {
        let zone = NSTimeZone.default, key = "\(format) \(zone.identifier)" as NSString
        if let formatter = formatters.object(forKey: key) { return formatter.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = zone
        formatter.dateFormat = format
        formatters.setObject(formatter, forKey: key)
        return formatter.string(from: date)
    }
}

/// One event's place in a day column.
struct EventSlot: Identifiable, Equatable {
    let event: DayEvent
    /// Minutes after midnight, limited to this day.
    let start: Int
    let end: Int
    var column = 0
    /// How many columns the events that overlap here share.
    var columns = 1
    var id: String { event.id }

    /// Shorter events are drawn this long, so their title fits.
    static let shortest = 30

    /// Events that overlap are placed side by side. One that runs past midnight
    /// shows on both days.
    static func slots(_ events: [DayEvent], on day: Date, calendar: Calendar = CalendarPeriod.calendar) -> [EventSlot] {
        let open = calendar.startOfDay(for: day), close = calendar.date(byAdding: .day, value: 1, to: open)!
        func minutes(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }
        var pending = events.filter { $0.start < close && ($0.start >= open || $0.end > open) }.map { event in
            let start = min(event.start < open ? 0 : minutes(event.start), 1440 - shortest)
            return EventSlot(event: event, start: start, end: max(event.end >= close ? 1440 : minutes(event.end), start + shortest))
        }.sorted { ($0.start, -$0.end, $0.id) < ($1.start, -$1.end, $1.id) }

        var placed: [EventSlot] = [], group: [EventSlot] = [], ends: [Int] = []
        func finishGroup() {
            placed += group.map { var slot = $0; slot.columns = ends.count; return slot }
            group = []; ends = []
        }
        while !pending.isEmpty {
            var slot = pending.removeFirst()
            if slot.start >= ends.max() ?? 0 { finishGroup() }
            slot.column = ends.firstIndex { $0 <= slot.start } ?? ends.count
            if slot.column == ends.count { ends.append(slot.end) } else { ends[slot.column] = slot.end }
            group.append(slot)
        }
        finishGroup()
        return placed
    }
}
