import Foundation
@testable import FoglioCore

@MainActor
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
        for (text, title) in ["Prepare for Monday": "Prepare", "Finish slides until friday": "Finish slides",
                              "Send invoice before Monday": "Send invoice", "Report due by Friday": "Report"] {
            Check.equal(parse(text).title, title, "“\(text)” leaves no stray word")
        }
        Check.equal(parse("Find out what this is for").title, "Find out what this is for", "linking words stay without a date")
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
        let cafe = [TaskItem(label: "Print the Café menu"), TaskItem(label: "Café menu"), TaskItem(label: "Menu", labels: ["café"])]
        Check.equal(SearchIndex.rank(cafe, query: "cafe", title: \.label) { $0.matches($1) }.map(\.label),
                    ["Café menu", "Print the Café menu", "Menu"], "accents are ignored when matching and ranking")
        Check.expect(Note(body: "# Lunch\nÀ la carte").matches("a la"), "accents are ignored in note text")
    }

    Check.suite("Search — what the panel lists") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("foglio-search-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root); store.load()
        for index in 1...9 { store.addTask(TaskItem(label: "Print batch \(index)")) }
        store.addTask(TaskItem(label: "Print finished", done: true))
        let workspace = SearchResult(id: "workspace", group: "Switch workspace", title: "Print shop", mark: .symbol("person.2"),
                                     action: .switchWorkspace {})
        @MainActor func results(_ text: String, team: Bool = false) -> [SearchResult] {
            SearchIndex.results(for: text, in: store, teamActive: team, workspaces: [workspace])
        }
        func groups(_ results: [SearchResult]) -> [String] {
            results.map(\.group).reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        }
        let empty = results("  ")
        Check.expect(groups(empty).first == "Actions" && groups(empty).suffix(2) == ["Go to", "Switch workspace"], "an empty search starts with actions")
        Check.equal(empty.filter { $0.group == "Tasks" }.count, 4, "an empty search suggests a few tasks")
        Check.expect(!empty.contains { $0.group == "Create" }, "an empty search offers no new task")
        let found = results(" print ")
        Check.equal(groups(found), ["Tasks", "Switch workspace", "Create"], "matches come before commands, with a new task last")
        Check.equal(found.filter { $0.group == "Tasks" }.count, SearchIndex.limit, "long lists are cut")
        Check.expect(!found.contains { $0.title == "Print finished" }, "open tasks come before finished ones")
        Check.equal(results("calendar").filter { $0.group == "Go to" }.map(\.shortcut), ["⌘4"], "pages show their shortcut")
        Check.expect(!results("calendar", team: true).contains { $0.group == "Go to" }, "teams have no calendar page")
        Check.equal(results("", team: true).filter { $0.group == "Go to" }.map(\.shortcut), ["⌘1", "⌘2", "⌘3", "⌘,"], "team shortcuts match the menu")
    }

    Check.suite("Search — going to a page closes it") {
        let suite = "foglio-search-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppState(defaults: defaults)
        state.searching = true; state.section = .tasks
        Check.expect(!state.searching, "a shortcut that changes the page closes search")
        state.searching = true; state.section = .tasks
        Check.expect(!state.searching, "so does a shortcut to the page already shown")
        state.searching = true; state.openNote(Note(body: "# Plan"))
        Check.expect(!state.searching, "so does opening a note from a shortcut")
    }
}
