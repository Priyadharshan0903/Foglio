import Foundation
@testable import FoglioCore

func calendarPeriodTests() {
    let calendar = CalendarPeriod.calendar
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    Check.suite("Calendar — the dates of a day, week and month") {
        let friday = date(2026, 12, 25, 15)
        let day = CalendarPeriod(scope: .day, date: friday), week = CalendarPeriod(scope: .week, date: friday), month = CalendarPeriod(scope: .month, date: friday)
        Check.equal(day.days, [date(2026, 12, 25)], "a day shows one date")
        Check.equal(day.range, week.range, "a day loads its whole week")
        Check.equal(week.days.map { calendar.component(.day, from: $0) }, Array(21...27), "a week runs from Monday to Sunday")
        Check.equal([month.days.first, month.days.last], [date(2026, 11, 30), date(2027, 1, 3)], "a month shows whole weeks")
        Check.expect(month.contains(date(2026, 12, 31, 23)) && !month.contains(date(2026, 11, 30)), "days of other months are not part of the month")
        for year in 2024...2030 { for number in 1...12 {
            let days = CalendarPeriod(scope: .month, date: date(year, number, 15)).days
            guard days.count % 7 == 0, (4...6).contains(days.count / 7), calendar.component(.weekday, from: days[0]) == 2 else {
                Check.expect(false, "\(number)/\(year) shows whole weeks"); return
            }
        } }
        Check.equal(CalendarPeriod(scope: .month, date: date(2026, 1, 31)).moved(by: 1).date, date(2026, 2, 1), "the next month is not skipped from the 31st")
        Check.equal(week.moved(by: -1).days.first, date(2026, 12, 14), "a week moves by seven days")
        Check.equal(day.moved(by: 1).days, [date(2026, 12, 26)], "a day moves by one")
        Check.equal([day.title, week.title, month.title], ["Friday, 25 December", "December 2026", "December 2026"], "titles name the dates")
        Check.equal(week.moved(by: 1).title, "Dec 2026 – Jan 2027", "a week across two years names both")
        Check.equal([week.label, week.moved(by: 1).label], ["21–27 Dec", "28 Dec–3 Jan"], "the date button shows the range")
        let overnight = DayEvent(id: "late", title: "late", start: date(2026, 12, 24, 23), end: date(2026, 12, 25, 1), location: "", organizer: "", attendees: [], calendar: "Work")
        Check.expect(day.overlaps(overnight) && week.overlaps(overnight), "an event continuing past midnight counts")
        Check.expect(!day.moved(by: 1).overlaps(overnight) && !week.moved(by: 1).overlaps(overnight), "and not after it ends")
    }
    Check.suite("Calendar — a week with a clock change has seven days") {
        let zone = NSTimeZone.default
        defer { NSTimeZone.default = zone }
        NSTimeZone.default = TimeZone(identifier: "Europe/Berlin")!
        let calendar = CalendarPeriod.calendar
        for day in [DateComponents(year: 2026, month: 3, day: 29, hour: 12), DateComponents(year: 2026, month: 10, day: 25, hour: 12)] {
            let week = CalendarSource.week(containing: calendar.date(from: day)!)
            Check.equal(calendar.dateComponents([.day, .hour], from: week.start, to: week.end), DateComponents(day: 7, hour: 0), "the week ends at midnight")
        }
    }
    Check.suite("Calendar — titles fit their event") {
        func lines(_ title: String, _ width: CGFloat, _ height: CGFloat) -> Int? { EventBlock.titleLines(title, in: CGSize(width: width, height: height)) }
        Check.expect(lines("Stand-up", 120, 25) == nil, "half an hour has one line for the title and time")
        Check.expect(lines("Homepage copy", 120, 53) == 2, "an hour has room for two title lines above the time")
        Check.expect((lines("Homepage copy", 120, 109) ?? 0) > 2, "a longer event has room for more")
        Check.expect(lines("Photography", 50, 109) == 1, "a word wider than the event is cut off, not broken")
        Check.expect(lines("Photography", 120, 109) != 1, "but not where the word fits")
    }
    Check.suite("Calendar — overlapping events share the width") {
        func event(_ id: String, _ start: Date, _ end: Date) -> DayEvent {
            DayEvent(id: id, title: id, start: start, end: end, location: "", organizer: "", attendees: [], calendar: "Work")
        }
        let day = date(2026, 12, 25)
        func at(_ hour: Int, _ minute: Int = 0) -> Date { date(2026, 12, 25, hour, minute) }
        func places(_ events: [DayEvent], on day: Date) -> [String] {
            EventSlot.slots(events, on: day).map { "\($0.id) \($0.column + 1)/\($0.columns) \($0.start)-\($0.end)" }
        }
        Check.equal(places([event("b", at(10), at(11)), event("a", at(9), at(10))], on: day), ["a 1/1 540-600", "b 1/1 600-660"], "events that touch keep the full width")
        Check.equal(places([event("a", at(9), at(12)), event("b", at(9, 30), at(10)), event("c", at(10), at(11)), event("d", at(13), at(14))], on: day),
                    ["a 1/2 540-720", "b 2/2 570-600", "c 2/2 600-660", "d 1/1 780-840"], "a free column is used again and later events are not narrowed")
        Check.equal(places([event("a", at(9), at(9, 5)), event("b", at(9, 10), at(9, 15))], on: day), ["a 1/2 540-570", "b 2/2 550-580"], "short events do not cover each other")
        let late = event("late", at(23), date(2026, 12, 26, 1))
        Check.equal(places([late], on: day), ["late 1/1 1380-1440"], "an event past midnight stops at the end of its day")
        Check.equal(places([late], on: date(2026, 12, 26)), ["late 1/1 0-60"], "and continues on the next")
        Check.equal(places([late], on: date(2026, 12, 27)), [], "but not after that")
        Check.equal(places([event("a", at(23, 50), at(23, 55))], on: day), ["a 1/1 1410-1440"], "an event at the end of the day stays inside it")
    }
}

/// Answers calendar downloads, slowly when the address says so.
private final class FeedStub: URLProtocol, @unchecked Sendable {
    typealias Answer = (delay: Double, title: String?)
    /// Downloads run off the main thread, so the queue is locked.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queue: [Answer] = []
    static var answers: [Answer] {
        get { lock.withLock { queue } }
        set { lock.withLock { queue = newValue } }
    }
    private static func next() -> Answer { lock.withLock { queue.isEmpty ? (delay: 0, title: "First") : queue.removeFirst() } }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "calendar.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let answer = Self.next()
        Thread.sleep(forTimeInterval: answer.delay)
        guard let title = answer.title else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let stamp = CalendarPeriod.text(Calendar.current.startOfDay(for: Date()), "yyyyMMdd")
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:1\r\nSUMMARY:\(title)\r\nDTSTART:\(stamp)T100000\r\nDTEND:\(stamp)T110000\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
func calendarReloadTests() async {
    let name = "FoglioCalendar-\(UUID())", defaults = UserDefaults(suiteName: name)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defaults.set("subscription", forKey: "calendarBackend"); defaults.set("https://calendar.invalid/basic.ics", forKey: "calendarURL")
    URLProtocol.registerClass(FeedStub.self)
    defer { URLProtocol.unregisterClass(FeedStub.self); defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
    Check.suite("Calendar — reloading keeps the dates that are shown") {}
    let calendar = CalendarSource(defaults: defaults, cacheRoot: root), month = CalendarPeriod(scope: .month, date: Date()).range
    // A source with a saved address starts reading as soon as it is made.
    await calendar.refresh(range: month)
    for _ in 0..<400 where calendar.events.isEmpty || calendar.isLoading { try? await Task.sleep(for: .milliseconds(5)) }
    Check.equal(calendar.events.map(\.title), ["First"], "a feed is read")
    let color = calendar.mark(for: calendar.events[0].calendar)
    Check.equal(color, Mark.allCases[0], "the first calendar gets the first color")
    FeedStub.answers = [(0, nil)]
    await calendar.reload()
    Check.equal(calendar.range, month, "a reload stays on the same dates")
    Check.expect(calendar.events.map(\.title) == ["First"] && calendar.status != nil && !calendar.isLoading, "without a connection the last events stay and the problem is reported")
    FeedStub.answers = [(0.4, "Old"), (0, "New")]
    let slow = Task { await calendar.reload() }
    for _ in 0..<400 where FeedStub.answers.count == 2 { try? await Task.sleep(for: .milliseconds(5)) }
    await calendar.refresh()
    await slow.value
    Check.equal(calendar.events.map(\.title), ["New"], "a slow answer does not replace a newer one")
    Check.expect(calendar.range == CalendarSource.week(containing: Date()) && calendar.status == nil, "and does not bring back its dates")
    Check.equal(CalendarSource(defaults: defaults, cacheRoot: root).mark(for: calendar.events[0].calendar), color, "a calendar keeps its color after a relaunch")
}
