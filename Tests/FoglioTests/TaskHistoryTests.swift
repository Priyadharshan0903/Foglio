#if FOGLIO_DEV
import Foundation
@testable import FoglioCore

@MainActor
func taskHistoryTests() async {
    Check.suite("Task history") {}
    let suite = "FoglioHistory-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let personal = Store(root: root); personal.load()
    let api = FixtureWorkspaceAPI()
    let session = WorkspaceSession(state: AppState(defaults: defaults), personal: personal, defaults: defaults, api: api)
    let maya = UUID(), ben = UUID(), task = UUID()
    api.directory = [api.organizations[0].id: [
        OrganizationMember(userId: maya, role: "owner", joinedAt: Date(), isCurrentUser: true, name: "Maya"),
        OrganizationMember(userId: ben, role: "member", joinedAt: Date(), isCurrentUser: false)]]

    func entry(_ seq: Int, by actor: UUID?, _ changes: String, action: String = "edited") -> String {
        #"{"seq":\#(seq),"action":"\#(action)","actorId":\#(actor.map { "\"\($0.uuidString.lowercased())\"" } ?? "null"),"occurredAt":"2026-12-24T09:30:00.123456Z","changes":[\#(changes)]}"#
    }
    func change(_ field: String, _ old: String, _ new: String) -> String { #"{"field":"\#(field)","old":\#(old),"new":\#(new)}"# }
    let link = #"{"id":"3f2a0000-0000-4000-8000-000000000000","ticketNumber":4}"#
    let everything = [
        change("assignee", "null", "\"\(ben.uuidString.lowercased())\""), change("blockedBy", "[]", "[\(link),\(link)]"),
        change("color", #"{"red":1}"#, "true"), change("description", "null", "null"), change("dueAt", "null", #""2027-01-02T11:00:00Z""#), change("dueOn", "null", #""2027-01-02""#),
        change("estimate", "1", "5"), change("labels", #"["A","B"]"#, "[]"), change("parent", link, "null"), change("priority", "0", "1"),
        change("project", "null", #""Website""#), change("status", #"{"id":"todo","name":"To do"}"#, #"{"id":"x","name":"In review"}"#),
        change("title", #""Old""#, #""New""#), change("type", #""task""#, #""bug""#)].joined(separator: ",")

    let unopened = await session.history(of: task)
    Check.expect(unopened == nil, "Personal tasks have no history")
    await session.perform(.list, selecting: api.first.id)

    api.histories[task] = #"{"hasMore":false,"history":["# + entry(9, by: maya, everything) + "," + entry(3, by: nil, "", action: "created") + "]}"
    guard case .success(let page) = await session.history(of: task) else { return Check.expect(false, "the history loads") }
    let text = TaskHistoryText(ticketKey: "PLAT", members: session.members(of: api.organizations[0].id))
    let words = page.entries[0].knownChanges.map { "\($0.field.label): \(text.text($0.change.before, of: $0.field)) > \(text.text($0.change.after, of: $0.field))" }
    let day = CalendarDay(text: "2027-01-02").date()!.formatted(.dateTime.day().month(.abbreviated).year())
    Check.equal(words, ["Title: Old > New", "Description: None > None", "Status: To do > In review", "Type: Task > Bug", "Priority: No priority > Urgent",
                        "Assignee: None > \(text.person(ben))", "Due date: None > \(day)", "Labels: A, B > None", "Project: None > Website",
                        "Estimate: 1 point > 5 points", "Parent: PLAT-4 > None", "Blocked by: None > PLAT-4, PLAT-4"],
                "every field is put in words, a due date is shown once, and an unknown field is left out")
    Check.expect(page.entries[1].deed == "created this" && page.entries[0].deed == nil && page.entries[1].knownChanges.isEmpty, "the creation has no changes")
    api.histories[task] = #"{"hasMore":false,"history":["# + entry(3, by: maya, change("trashed", "true", "false")) + "," + entry(2, by: ben, change("trashed", "false", "true")) + "]}"
    if case .success(let page) = await session.history(of: task) {
        Check.expect(page.entries.map(\.deed) == ["restored this", "deleted this"] && page.entries.allSatisfy(\.knownChanges.isEmpty), "the history says who deleted and restored the task")
    } else { Check.expect(false, "the history of a restored task loads") }
    Check.equal([maya, ben, UUID(), nil].map(text.person), ["Maya", "Person \(ben.uuidString.prefix(4))", "Former member", "Deleted account"], "people are named, also after they left")
    Check.equal(TaskHistoryText(ticketKey: "", members: nil).person(maya), "Someone", "nobody is called a former member before the members load")

    let cleo = UUID()
    api.directory[api.organizations[0].id]?.append(OrganizationMember(userId: cleo, role: "member", joinedAt: Date(), isCurrentUser: false, name: "Cleo"))
    _ = await session.history(of: task)
    Check.equal(TaskHistoryText(ticketKey: "PLAT", members: session.members(of: api.organizations[0].id)).person(cleo), "Cleo", "someone who joined after the members loaded is named when a history opens")

    let now = Clock.now(), yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
    Check.equal([now, yesterday].map(TaskHistoryText.time), ["Today, \(Clock.hhmm(now))", "Yesterday, \(Clock.hhmm(yesterday))"], "recent edits show the day in words")

    api.histories[task] = #"{"hasMore":false,"history":["# + (1...60).reversed().map { entry($0, by: maya, change("priority", "1", "2")) }.joined(separator: ",") + "]}"
    if case .success(let newest) = await session.history(of: task), case .success(let rest) = await session.history(of: task, before: newest.entries.last?.seq) {
        Check.expect(newest.entries.count == 50 && newest.hasMore && rest.entries.map(\.seq) == Array((1...10).reversed()) && !rest.hasMore, "earlier edits follow the last one shown")
    } else { Check.expect(false, "both pages load") }

    func problem(_ result: Result<TaskHistory, WorkspaceError>?) -> String? {
        if case .failure(let error) = result { error.message } else { nil }
    }
    let gone = await session.history(of: UUID())
    Check.equal(problem(gone), "This was deleted by someone in your team.", "the server's reason is shown")
    api.offline = true
    let offline = await session.history(of: task)
    Check.expect(problem(offline)?.contains("reach the server") == true, "being offline is explained")
}
#endif
