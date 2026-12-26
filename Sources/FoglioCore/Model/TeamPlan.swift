import Foundation

/// What a team plans its tasks with. Empty in Personal, where labels and projects are
/// only names on tasks.
struct TeamPlan: Codable, Equatable {
    var labels: [TeamLabel] = []
    var projects: [TeamProject] = []

    init() {}
    /// A list that is missing was added by a newer version.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        labels = try values.decodeIfPresent([TeamLabel].self, forKey: .labels) ?? []
        projects = try values.decodeIfPresent([TeamProject].self, forKey: .projects) ?? []
    }

    /// Without an item, it was deleted.
    mutating func set<Item: TeamPlanItem>(_ id: UUID, _ item: Item?) {
        var list = self[keyPath: Item.list].filter { $0.id != id }
        if let item { list.append(item) }
        self[keyPath: Item.list] = list.sorted(by: Item.inOrder)
    }

    /// The server ignores case as well.
    func label(named name: String) -> TeamLabel? { labels.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    func project(named name: String) -> TeamProject? { projects.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
}

/// One entry of a list that the team's server keeps.
protocol TeamPlanItem: Codable, Equatable, Identifiable where ID == UUID {
    /// Its name in the change feed, and in the address of the list.
    static var kind: String { get }
    static var list: WritableKeyPath<TeamPlan, [Self]> { get }
    static func inOrder(_ a: Self, _ b: Self) -> Bool
}

struct TeamLabel: TeamPlanItem {
    let id: UUID
    var name: String
    /// "#rrggbb", or `nil` for a color that follows from the name.
    var color: String?

    static let kind = "label"
    static var list: WritableKeyPath<TeamPlan, [TeamLabel]> { \.labels }
    static func inOrder(_ a: TeamLabel, _ b: TeamLabel) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
}

struct TeamProject: TeamPlanItem {
    enum Status: String, Codable, CaseIterable {
        case backlog, planned, started, paused, completed, canceled
        var label: String { rawValue.capitalized }
        var isClosed: Bool { self == .completed || self == .canceled }
        /// A status from a newer server still shows the project.
        init(from decoder: Decoder) throws { self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .backlog }
    }

    let id: UUID
    var name: String
    var description: String
    var status: Status
    var leadId: UUID?
    var startOn: CalendarDay?
    var targetOn: CalendarDay?
    var teamIds: [UUID]

    static let kind = "project"
    static var list: WritableKeyPath<TeamPlan, [TeamProject]> { \.projects }
    static func inOrder(_ a: TeamProject, _ b: TeamProject) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
}

/// A day without a time, which is the same day for everyone.
struct CalendarDay: Codable, Hashable, Comparable {
    /// "2026-01-31"
    let text: String

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = Self.gregorian(in: calendar).dateComponents([.year, .month, .day], from: date)
        text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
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
