import SwiftUI

/// Search, people and filters above the tasks. Filters move into the More menu
/// when the window is too narrow for them.
struct TaskFilterBar<Trailing: View>: View {
    @Bindable var state: AppState
    let store: Store
    /// Every task on the page before filtering.
    let tasks: [TaskItem]
    @Binding var filter: TaskFilter
    /// Whether anything is hidden or reordered, including from the More menu.
    let active: Bool
    let more: [DropdownOption]
    let clear: () -> Void
    @ViewBuilder let trailing: (_ compact: Bool) -> Trailing
    /// Measured, because offering several layouts would rebuild the search
    /// field when one no longer fits, and take the caret out of it.
    @State private var width: CGFloat = 1000
    @Environment(\.theme) private var theme

    var body: some View {
        row(people: width >= Theme.scaled(920) ? 5 : 3, compact: width < Theme.scaled(780))
            .padding(.leading, Theme.Size.gutter).padding(.trailing, 16).padding(.top, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func row(people: Int, compact: Bool) -> some View {
        HStack(spacing: 2) {
            PageFilterField(state: state, placeholder: "Search tasks", width: compact ? 160 : 190).padding(.trailing, 10)
            PeopleFilter(store: store, people: TaskFilter.people(in: tasks), limit: people, selection: $filter.people).padding(.trailing, 10)
            if !compact {
                if !stories.isEmpty { menu("Story", count: filter.stories.count, search: "Find a story", options: storyOptions) }
                menu("Type", count: filter.kinds.count, search: "Find a type", options: kindOptions)
                menu("Priority", count: filter.priorities.count, search: "Find a priority", options: priorityOptions)
                if !cycles.isEmpty { menu("Cycle", count: filter.cycles.count, search: "Find a cycle", options: cycleOptions) }
            }
            let hidden = compact ? filter.stories.count + filter.kinds.count + filter.priorities.count + filter.cycles.count : 0
            ThemedDropdown(title: "More filters and sorting", theme: theme, value: hidden == 0 ? "More" : "More (\(hidden))", symbol: .listFilter,
                           tint: hidden == 0 ? nil : theme.accentDeep, placeholder: true, options: (compact ? compactOptions : []) + more).fixedSize()
            if active {
                Button("Clear", action: clear).buttonStyle(.flat).font(Theme.font(.label, .medium)).foregroundStyle(theme.accentDeep)
                    .padding(.horizontal, 6).frame(height: Theme.Size.control).fixedSize().help("Clear search, filters and sorting")
            }
            Spacer(minLength: 8)
            trailing(compact)
        }
    }

    private func menu(_ title: String, count: Int, search: String, options: [DropdownOption]) -> some View {
        ThemedDropdown(title: title + " filter", theme: theme, value: count == 0 ? title : "\(title) (\(count))",
                       tint: count == 0 ? nil : theme.accentDeep, placeholder: true, search: search, multiple: true, options: options).fixedSize()
    }

    /// A submenu with nothing in it would be an item that does nothing.
    private var compactOptions: [DropdownOption] {
        var options: [DropdownOption] = [
            .submenu("Type", kindOptions, symbol: .shapes), .submenu("Priority", priorityOptions, symbol: .chart)
        ]
        if !cycles.isEmpty { options.append(.submenu("Cycle", cycleOptions, symbol: .calendar)) }
        if !stories.isEmpty { options.insert(.submenu("Story", storyOptions, symbol: .bookmark), at: 0) }
        return options
    }

    private var stories: [TaskItem] { tasks.filter { $0.kind == .story } }
    private var storyOptions: [DropdownOption] {
        stories.map { story in
            DropdownOption(story.ticketID + " · " + story.label, image: story.kind.image, selected: filter.stories.contains(story.id)) { filter.stories.toggle(story.id) }
        }
    }
    private var cycles: [TeamCycle] { store.plan.cycles }
    /// The newest first, as those are looked at most.
    private var cycleOptions: [DropdownOption] {
        cycles.reversed().map { cycle in
            DropdownOption(cycle.label, .calendar, selected: filter.cycles.contains(cycle.id), hint: cycle.phase() == .running ? "Now" : cycle.dates) { filter.cycles.toggle(cycle.id) }
        }
    }
    private var kindOptions: [DropdownOption] {
        TaskKind.allCases.map { kind in
            DropdownOption(kind.label, image: kind.image, selected: filter.kinds.contains(kind)) { filter.kinds.toggle(kind) }
        }
    }
    private var priorityOptions: [DropdownOption] {
        TaskPriority.allCases.map { priority in
            DropdownOption(priority.label, image: priority.image(theme), selected: filter.priorities.contains(priority)) { filter.priorities.toggle(priority) }
        }
    }
}

/// Overlapping avatars that filter by person. The rest are behind a count.
struct PeopleFilter: View {
    let store: Store
    let people: [Assignee]
    let limit: Int
    @Binding var selection: Set<Assignee>
    @Environment(\.theme) private var theme
    private var size: CGFloat { Theme.scaled(28) }

    var body: some View {
        // A count that hides one person takes the room of that person.
        let shown = people.count <= limit + 1 ? people : Array(people.prefix(limit)), rest = people.dropFirst(shown.count)
        HStack(spacing: -5) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, person in
                let selected = selection.contains(person)
                Button { selection.toggle(person) } label: {
                    avatar(person).padding(2).background(theme.page, in: Circle())
                        .overlay { Circle().strokeBorder(selected ? theme.accentDeep : .clear, lineWidth: 2) }
                        .contentShape(Circle())
                }
                .buttonStyle(.flat).zIndex(selected ? 100 : Double(shown.count - index))
                .help(store.label(of: person)).accessibilityLabel("Show \(store.label(of: person))").accessibilityAddTraits(selected ? .isSelected : [])
            }
            if !rest.isEmpty {
                let chosen = rest.filter(selection.contains).count
                ThemedDropdown(title: "More people", theme: theme, value: "+\(rest.count)", outlined: true, tint: chosen > 0 ? theme.accentDeep : nil,
                               search: "Find a person", multiple: true, options: rest.map { person in
                    DropdownOption(store.label(of: person), .user, selected: selection.contains(person)) { selection.toggle(person) }
                }).fixedSize().padding(.leading, 10)
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("People")
    }

    @ViewBuilder private func avatar(_ person: Assignee) -> some View {
        if person == .nobody {
            GlyphIcon(.user).foregroundStyle(theme.muted).frame(width: size, height: size).background(theme.selected, in: Circle())
        } else { AssigneeMark(name: store.name(of: person), size: size) }
    }
}
