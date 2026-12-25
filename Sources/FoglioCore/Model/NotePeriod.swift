import Foundation

/// How long ago a note was edited, in the steps the note list is grouped by.
enum NotePeriod: CaseIterable {
    case today, yesterday, week, month, earlier

    var label: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .week: "Previous 7 days"
        case .month: "Previous 30 days"
        case .earlier: "Earlier"
        }
    }

    /// Counts calendar days, not hours. A date in the future is today.
    init(of date: Date, now: Date = Clock.now(), calendar: Calendar = .current) {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        self = switch days {
        case ...0: .today
        case 1: .yesterday
        case 2...7: .week
        case 8...30: .month
        default: .earlier
        }
    }

    /// The periods that have notes. Notes keep their order.
    static func groups(_ notes: [Note], now: Date = Clock.now(), calendar: Calendar = .current) -> [(period: NotePeriod, notes: [Note])] {
        let grouped = Dictionary(grouping: notes) { NotePeriod(of: $0.updatedAt, now: now, calendar: calendar) }
        return allCases.compactMap { period in grouped[period].map { (period, $0) } }
    }
}
