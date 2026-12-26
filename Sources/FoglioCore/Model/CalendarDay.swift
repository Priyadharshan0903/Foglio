import Foundation

/// A day without a time, which is the same day for everyone.
struct CalendarDay: Codable, Hashable, Comparable {
    /// "2026-01-31"
    let text: String

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = Self.gregorian(in: calendar).dateComponents([.year, .month, .day], from: date)
        text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
    init(text: String) { self.text = text }
    init(from decoder: Decoder) throws { text = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    /// When the day starts here, or `nil` for text that is not a day.
    func date(calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Self.gregorian(in: calendar).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    /// The Mac may use another calendar, but the server does not.
    private static func gregorian(in calendar: Calendar) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = calendar.timeZone
        return result
    }
    static func < (a: CalendarDay, b: CalendarDay) -> Bool { a.text < b.text }
}
