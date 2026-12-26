import Foundation

/// Someone whom a team's tasks can be assigned to.
struct TeamPerson: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String?
    var email: String?
    var isCurrentUser = false
    /// They stay in the list after they leave, because their tasks stay assigned to them.
    var left = false
    /// Tells people without a name apart. Everyone can read out their own.
    var code: String { String(id.uuidString.prefix(4)) }
    var label: String {
        let known = name ?? (isCurrentUser ? "You (\(code))" : "Person \(code)")
        return left ? known + " (left the team)" : known
    }
}

/// Tasks are filtered and grouped by this and not by the name, because two people can have the same one.
enum Assignee: Hashable {
    case nobody
    /// Typed on this Mac. A team task can still have one from before people could be chosen.
    case name(String)
    case person(UUID)

    init(name: String) { self = name.isEmpty ? .nobody : .name(name) }
}

extension TaskItem {
    var assignedTo: Assignee { assigneeID.map(Assignee.person) ?? Assignee(name: assignee ?? "") }
}

extension Store {
    func name(of assignee: Assignee) -> String {
        switch assignee {
        case .nobody: "Unassigned"
        case .name(let name): name
        case .person(let id): people.first { $0.id == id }?.label ?? (people.isEmpty ? "Someone" : "Former member")
        }
    }

    /// The name with an email, for someone who shares their name with another person.
    func label(of assignee: Assignee) -> String {
        guard case .person(let id) = assignee, let detail = detail(of: id) else { return name(of: assignee) }
        return "\(name(of: assignee)) · \(detail)"
    }

    func detail(of id: UUID) -> String? {
        guard let person = people.first(where: { $0.id == id }),
              people.contains(where: { $0.id != id && $0.label.caseInsensitiveCompare(person.label) == .orderedSame }) else { return nil }
        return person.email ?? person.code
    }

    /// The people to choose from, with the one using this Mac first.
    var assignablePeople: [TeamPerson] {
        people.filter { !$0.left }.sorted { a, b in
            if a.isCurrentUser != b.isCurrentUser { return a.isCurrentUser }
            let order = a.label.localizedStandardCompare(b.label)
            return order == .orderedSame ? (a.email ?? a.code) < (b.email ?? b.code) : order == .orderedAscending
        }
    }

    /// The server refuses anyone outside the team, and a typed name would reach nobody.
    func canAssign(_ assignee: Assignee) -> Bool {
        switch assignee {
        case .nobody: true
        case .name: !choosesPeople
        case .person(let id): choosesPeople && people.contains { $0.id == id && !$0.left }
        }
    }

    /// Keeps the name with the ID, so every view, search and export shows it without a lookup.
    func assign(_ assignee: Assignee, to task: inout TaskItem) {
        switch assignee {
        case .nobody: (task.assigneeID, task.assignee) = (nil, nil)
        case .name(let name): (task.assigneeID, task.assignee) = (nil, name)
        case .person(let id): (task.assigneeID, task.assignee) = (id, name(of: assignee))
        }
    }
}
