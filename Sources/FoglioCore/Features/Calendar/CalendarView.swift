import SwiftUI
import AppKit

/// Meetings from the selected source, for a day, a week or a month.
struct CalendarView: View {
    @Bindable var state: AppState
    let store: Store
    let calendar: CalendarSource

    @State private var date = Date()
    @State private var selected: DayEvent?
    @State private var choosingDate = false
    @State private var choosingSource = false
    @State private var openedURL = ""
    @State private var scrollRequests = 0
    @State private var width: CGFloat = 1000
    private var theme: Theme { state.theme }
    private var period: CalendarPeriod { CalendarPeriod(scope: state.calendarScope, date: date) }
    private var actions: EventActions {
        EventActions(open: { selected = $0 }, takeNotes: { state.takeNotes(on: $0, in: store) }, addFollowUp: { state.addFollowUp(for: $0, in: store) })
    }

    var body: some View {
        VStack(spacing: 0) {
            if calendar.needsSetup {
                PageHeader("Calendar") {}.overlay(alignment: .bottom) { PageLine() }
                ScrollView {
                    CalendarSetup(calendar: calendar, theme: theme)
                        .padding(.horizontal, Theme.Size.gutter).padding(.vertical, 24).frame(maxWidth: .infinity)
                }
            } else {
                header
                notice
                grid
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .background(theme.page).tint(theme.accentDeep).environment(\.theme, theme)
        // Not `.task`, which would cancel a download when the dates change.
        .onChange(of: period.range, initial: true) { _, range in Task { await calendar.refresh(range: range) } }
        .onChange(of: state.selectedEventId, initial: true) { openSelected() }
        .onChange(of: calendar.events) { openSelected() }
        .sheet(isPresented: $choosingSource, onDismiss: reloadEditedAddress) { sourceSheet }
        .sheet(item: $selected) { event in
            EventDetailSheet(
                state: state,
                event: event,
                onTakeNotes: { selected = nil; actions.takeNotes(event) },
                onAddFollowUp: { selected = nil; actions.addFollowUp(event) },
                onClose: { selected = nil }
            )
        }
    }

    /// Opens the event that was clicked in Today.
    private func openSelected() {
        guard let id = state.selectedEventId, let event = calendar.events.first(where: { $0.id == id }) else { return }
        state.selectedEventId = nil
        date = event.start; selected = event
    }

    /// The address field only saves what is typed, so closing the sheet reads it.
    private func reloadEditedAddress() {
        guard calendar.backend == .subscription, calendar.subscriptionURL != openedURL else { return }
        Task { await calendar.reload() }
    }

    // MARK: - Header

    private var compact: Bool { width < 800 }

    private var subtitle: String {
        if calendar.isLoading && calendar.events.isEmpty { return "Loading…" }
        let count = calendar.events.filter(period.overlaps).count
        let events = count == 0 ? "No events" : count == 1 ? "1 event" : "\(count) events"
        guard calendar.backend == .file, let age = calendar.snapshotAge else { return events }
        return "\(events) · exported \(age)"
    }

    private var header: some View {
        PageHeader(period.title, subtitle: subtitle) {
            HStack(spacing: 2) {
                step(.chevronLeft, "Previous", -1)
                Button("Today") { date = Date(); scrollRequests += 1 }.buttonStyle(.secondaryAction).help("Show today")
                step(.chevronRight, "Next", 1)
            }
            Button { choosingDate.toggle() } label: {
                if compact { GlyphIcon(.calendar) } else { Label(period.label, icon: .calendar).monospacedDigit() }
            }
            .buttonStyle(.secondaryAction).help("Go to a date").accessibilityLabel("Go to a date").accessibilityValue(period.label)
            .dropdown(isPresented: $choosingDate) {
                ThemedDateCalendar(selection: Binding { date } set: { if let day = $0 { date = day } }, theme: theme,
                                   dates: DatePickerCalendar(calendar: CalendarPeriod.calendar), clearable: false, onClose: { choosingDate = false })
            }
            SegmentedControl(title: "Show", selection: $state.calendarScope, options: CalendarScope.allCases.map { ($0, $0.label) })
            ThemedDropdown(title: "Calendar options", theme: theme, symbol: .ellipsis, options: [
                DropdownOption("Refresh", .rotateCw) { Task { await calendar.reload() } },
                DropdownOption("Calendar source…", .settings) { choosingSource = true }
            ])
        }.overlay(alignment: .bottom) { PageLine() }
    }

    private func step(_ icon: Glyph, _ label: String, _ steps: Int) -> some View {
        let label = "\(label) \(state.calendarScope.rawValue)"
        return Button { date = period.moved(by: steps).date } label: {
            GlyphIcon(icon).foregroundStyle(theme.muted).iconButtonFrame().hoverHighlight(theme, cornerRadius: Theme.Radius.control)
        }.buttonStyle(.flat).help(label).accessibilityLabel(label)
    }

    /// Says when the events on the page may be wrong or out of date.
    @ViewBuilder private var notice: some View {
        if let status = calendar.status {
            NoticeBar(status) { Button("Calendar source…") { choosingSource = true } }
        } else if calendar.snapshotIsStale, let age = calendar.snapshotAge {
            NoticeBar("This calendar was exported \(age). Later changes are not in it.") {
                Button("Export again") { NSWorkspace.shared.open(CalendarSource.googleExportURL) }
            }
        }
    }

    // MARK: - Content

    private var grid: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        let mark: (DayEvent) -> Mark = { calendar.mark(for: $0.calendar) }
        return Group {
            if period.scope == .month {
                MonthGrid(period: period, events: calendar.events, mark: mark, actions: actions, onShowDay: showDay).transition(.opacity)
            } else {
                DayGrid(days: period.days, events: calendar.events, mark: mark, actions: actions, scrollRequests: scrollRequests).transition(.opacity)
            }
        }
            .clipShape(shape).overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
            .padding(.horizontal, Theme.Size.gutter).padding(.vertical, 16)
            .motion(Motion.fade, value: state.calendarScope)
    }

    private func showDay(_ day: Date) {
        date = day; state.calendarScope = .day
    }

    private var sourceSheet: some View {
        VStack(alignment: .trailing, spacing: 14) {
            CalendarSetup(calendar: calendar, theme: theme)
            Button("Done") { choosingSource = false }.buttonStyle(.secondaryAction).keyboardShortcut(.cancelAction)
        }
        .padding(20).frame(width: Theme.scaled(600)).environment(\.theme, theme)
        .background(theme.bg).tint(theme.accentDeep).preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear { openedURL = calendar.subscriptionURL }
    }
}

/// One line about a problem, with the way to solve it.
struct NoticeBar<Action: View>: View {
    let message: String
    @ViewBuilder let action: Action
    @Environment(\.theme) private var theme
    init(_ message: String, @ViewBuilder action: () -> Action) { self.message = message; self.action = action() }
    var body: some View {
        HStack(spacing: 9) {
            GlyphIcon(.triangleAlert).foregroundStyle(theme.attention)
            Text(message).font(Theme.font(.label)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action.buttonStyle(.secondaryAction).fixedSize()
        }
        .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 5)
        .background(theme.attention.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .padding(.horizontal, Theme.Size.gutter).padding(.top, 12)
        .accessibilityElement(children: .contain)
    }
}
