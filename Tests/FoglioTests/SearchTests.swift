import Foundation
@testable import FoglioCore

func searchTests() {
    let calendar = Calendar.current
    // A Thursday.
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15))!
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }
    func parse(_ text: String) -> QuickTask { QuickTask(text, now: now) }

    Check.suite("Search — a typed task keeps its title and reads the date and priority at the end") {
        let task = parse("Send the proofs tomorrow, urgent")
        Check.equal(task.title, "Send the proofs", "date and priority leave the title")
        Check.equal(task.dueDate, day(1), "tomorrow is a due date")
        Check.equal(task.priority, .urgent, "urgent is a priority")
        Check.equal(parse("Call the printer on Monday").dueDate, day(4), "a weekday means the next one")
        Check.equal(parse("Call the printer on Monday").title, "Call the printer", "the linking word is dropped")
        Check.equal(parse("Plan review thursday").dueDate, day(7), "today's weekday means next week")
        Check.equal(parse("Sort files low priority").priority, .low, "a named priority is read")
        Check.equal(parse("Write today’s summary for Mira").title, "Write today’s summary for Mira", "words elsewhere are kept")
        Check.expect(parse("Today").title == "Today" && parse("Today").dueDate == nil, "a title is never emptied")
        Check.expect(parse("Set priority").priority == nil, "priority alone means nothing")
    }

    Check.suite("Search — closer title matches come first") {
        let tasks = ["Reprint labels", "Order print stock", "Print proofs"].map { TaskItem(label: $0) }
            + [TaskItem(label: "Archive", meta: "Old print runs")]
        let found = SearchIndex.rank(tasks, query: "print", title: \.label) { $0.matches($1) }
        Check.equal(found.map(\.label), ["Print proofs", "Reprint labels", "Order print stock", "Archive"], "prefix, title, then description")
        Check.equal(SearchIndex.rank(tasks, query: "zzz", title: \.label) { $0.matches($1) }.count, 0, "no match returns nothing")
    }
}
