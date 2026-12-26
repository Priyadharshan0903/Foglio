#if FOGLIO_DEV
import Foundation

/// One page of what happened to a team task, newest first.
struct TaskHistory: Decodable {
    struct Entry: Decodable, Identifiable {
        let seq: Int
        let action: String
        /// Missing after that account was deleted.
        let actorId: UUID?
        let occurredAt: Date
        let changes: [Change]
        var id: Int { seq }
        /// What happened to the whole task, for an entry that is not about its fields.
        var deed: String? {
            if action == "created" { return "created this" }
            return changes.first { $0.field == "trashed" }.map { $0.after == .flag(true) ? "deleted this" : "restored this" }
        }
        /// In the order the task shows its fields. A newer server may send fields this version does not know.
        var knownChanges: [(field: Field, change: Change)] {
            Field.allCases.compactMap { field in changes.first { $0.field == field.rawValue }.map { (field, $0) } }
        }
    }

    struct Change: Decodable {
        enum CodingKeys: String, CodingKey { case field, before = "old", after = "new" }
        let field: String
        let before: Value?
        let after: Value?
    }

    /// The server also names `dueAt`, which says nothing that `dueOn` does not.
    enum Field: String, CaseIterable {
        case title, description, status, type, priority, assignee, dueOn, labels, project, cycle, estimate, parent, blockedBy, relatesTo, duplicates

        var label: String {
            switch self {
            case .dueOn: "Due date"
            case .blockedBy: "Blocked by"
            case .relatesTo: "Relates to"
            default: rawValue.capitalized
            }
        }
    }

    enum Value: Decodable, Equatable {
        case text(String), number(Int), flag(Bool), ticket(Int), list([Value]), unknown

        private struct Reference: Decodable { let name: String?, ticketNumber: Int?, number: Int? }

        /// Never fails, so one value of a new kind does not hide the whole history.
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let flag = try? value.decode(Bool.self) {
                self = .flag(flag)
            } else if let number = try? value.decode(Int.self) {
                self = .number(number)
            } else if let text = try? value.decode(String.self) {
                self = .text(text)
            } else if let list = try? value.decode([Value].self) {
                self = .list(list)
            } else if let reference = try? value.decode(Reference.self), let number = reference.number {
                self = .text(TeamCycle.label(number, reference.name))
            } else if let reference = try? value.decode(Reference.self), let name = reference.name {
                self = .text(name)
            } else if let reference = try? value.decode(Reference.self), let number = reference.ticketNumber {
                self = .ticket(number)
            } else {
                self = .unknown
            }
        }
    }

    enum CodingKeys: String, CodingKey { case entries = "history", hasMore }
    var entries: [Entry]
    var hasMore: Bool
}

/// Puts the values of a history in words.
struct TaskHistoryText {
    let ticketKey: String
    /// `nil` until the members have loaded.
    let members: [OrganizationMember]?

    func person(_ id: UUID?) -> String {
        guard let id else { return "Deleted account" }
        guard let members else { return "Someone" }
        return members.first { $0.id == id }?.label ?? "Former member"
    }

    func text(_ value: TaskHistory.Value?, of field: TaskHistory.Field) -> String {
        switch (value, field) {
        case (nil, _), (.list([]), _): "None"
        case let (.number(number), .priority): TaskPriority(rawValue: number)?.label ?? "\(number)"
        case let (.number(number), .estimate): number == 1 ? "1 point" : "\(number) points"
        case let (.number(number), _): "\(number)"
        case let (.text(text), .type): TaskType(rawValue: text)?.label ?? text
        case let (.text(text), .assignee): person(UUID(uuidString: text))
        case let (.text(text), .dueOn): CalendarDay(text: text).date()?.formatted(.dateTime.day().month(.abbreviated).year()) ?? text
        case let (.text(text), _): text
        case let (.ticket(number), _): "\(ticketKey)-\(number)"
        case let (.list(values), _): values.map { self.text($0, of: field) }.joined(separator: ", ")
        case (.unknown, _), (.flag, _): "Something else"
        }
    }

    static func time(_ date: Date) -> String {
        let clock = Clock.hhmm(date), calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: Clock.now()) { return "Today, \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: Clock.now()), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday, \(clock)" }
        return "\(date.formatted(.dateTime.day().month(.abbreviated).year())), \(clock)"
    }
}
#endif
