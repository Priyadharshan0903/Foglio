import SwiftUI

/// Chooses the assignee of a team task. Unlike the field in Personal, it takes no other text.
struct PersonField: View {
    let store: Store
    @Binding var selection: Assignee
    @Environment(\.theme) private var theme

    var body: some View {
        ThemedDropdown(title: "Assignee", theme: theme, value: store.label(of: selection), field: true, placeholder: selection == .nobody,
                       search: "Find a person", bestFirst: true, noMatches: "Nobody on this team matches",
                       options: Self.options(store: store, selection: selection) { selection = $0 })
    }

    /// "Unassigned" comes last and cannot be found by typing, so Return never picks it by accident.
    static func options(store: Store, selection: Assignee, choose: @escaping (Assignee) -> Void) -> [DropdownOption] {
        var options = store.assignablePeople.map { person in
            DropdownOption(person.label, .user, selected: selection == .person(person.id), hint: store.detail(of: person.id)) { choose(.person(person.id)) }
        }
        if options.isEmpty { options = [DropdownOption("The team has not loaded yet", enabled: false) {}] }
        var nobody = DropdownOption(store.name(of: .nobody), .minus, selected: selection == .nobody) { choose(.nobody) }
        nobody.searchable = false
        return options + [nobody]
    }
}
