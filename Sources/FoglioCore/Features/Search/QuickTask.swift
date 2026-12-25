import Foundation

/// Reads a due date and priority from the end of a typed task title, such as
/// "Send the proofs tomorrow, urgent". Words elsewhere stay in the title.
struct QuickTask: Equatable {
    var title: String
    var dueDate: Date?
    var priority: TaskPriority?

    init(_ text: String, now: Date = Clock.now(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        func bare(_ word: String) -> String { word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.")) }
        while words.count > 1, let last = words.last.map(bare) {
            if priority == nil, last == "urgent" {
                priority = .urgent; words.removeLast(); continue
            }
            if priority == nil, last == "priority", words.count > 2,
               let level = ["high": TaskPriority.high, "normal": .normal, "low": .low][bare(words[words.count - 2])] {
                priority = level; words.removeLast(2); continue
            }
            if dueDate == nil, let day = Self.day(last, from: today, calendar: calendar) {
                dueDate = day; words.removeLast()
                for linking in Self.linkingWords where words.count > 1 && linking.contains(bare(words[words.count - 1])) {
                    words.removeLast()
                }
                continue
            }
            break
        }
        title = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ", "))
    }

    /// Words that lead to a date and mean nothing without it, nearest first,
    /// as in "due by Friday".
    private static let linkingWords: [Set<String>] = [["on", "by", "for", "until", "till", "before"], ["due"]]

    private static func day(_ word: String, from today: Date, calendar: Calendar) -> Date? {
        if word == "today" { return today }
        if word == "tomorrow" { return calendar.date(byAdding: .day, value: 1, to: today) }
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        guard let index = names.firstIndex(of: word) else { return nil }
        return calendar.nextDate(after: today, matching: DateComponents(weekday: index + 1), matchingPolicy: .nextTime)
            .map(calendar.startOfDay(for:))
    }

    var detail: String {
        [dueDate.map { "Due \($0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))" }, priority?.label]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
