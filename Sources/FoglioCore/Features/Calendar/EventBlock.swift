import SwiftUI

extension DayEvent {
    var time: String { "\(Clock.hhmm(start))–\(Clock.hhmm(end))" }
    var place: String? { location.isEmpty || location == "No location" ? nil : location }
    /// The place for a short line, with a meeting link replaced by its service.
    var placeName: String? {
        guard let place, let url = joinURL, let host = url.host?.lowercased() else { return place }
        let names = ["meet.google.com": "Google Meet", "zoom.us": "Zoom", "teams.microsoft.com": "Microsoft Teams", "webex.com": "Webex"]
        let room = place.replacingOccurrences(of: #"https?://[^\s,;)]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\(\s*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;|–—-")))
        return room.isEmpty ? names.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value : room
    }
    /// Under way, or about to start.
    var isSoon: Bool { !isPast && start.timeIntervalSinceNow < 10 * 60 }
    var host: String? { organizer.isEmpty || organizer == "—" ? nil : organizer }
}

/// A meeting in the day and week views: its time on a strip above its title, or
/// both on one line when it is short.
struct EventBlock: View {
    let event: DayEvent
    let mark: Mark
    let height: CGFloat
    @Environment(\.theme) private var theme

    private var strip: CGFloat { Theme.scaled(21) }
    private var title: some View { Text(event.title).font(Theme.font(.caption, .medium)) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        let soft = mark.soft(theme)
        Group {
            if height >= strip + Theme.scaled(22) {
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        Text(event.time).fixedSize()
                        Text(Clock.hhmm(event.start)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .font(Theme.font(.caption)).monospacedDigit().padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: strip).background(soft)
                    Text(event.title).font(Theme.font(.label, .medium)).multilineTextAlignment(.leading)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }.background(soft.opacity(0.45))
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { title; Text(Clock.hhmm(event.start)).font(Theme.font(.caption)).monospacedDigit() }.fixedSize()
                    title
                }
                .lineLimit(1).padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(soft)
            }
        }
        .foregroundStyle(mark.color(theme))
        // The grid lines stop at the event.
        .background(theme.page).clipShape(shape)
        .overlay { shape.strokeBorder(mark.vivid(theme).opacity(0.35)) }
        .opacity(event.isPast ? 0.7 : 1)
        .contentShape(shape)
    }
}

/// Opens an event, with its other actions in the context menu.
struct EventButton<Content: View>: View {
    let event: DayEvent
    let actions: EventActions
    @ViewBuilder let content: Content
    var body: some View {
        Button { actions.open(event) } label: { content }
            .buttonStyle(.flat)
            .contextMenu {
                Button("Open") { actions.open(event) }
                if let url = event.joinURL { Button("Join") { NSWorkspace.shared.open(url) } }
                Divider()
                Button("Take notes") { actions.takeNotes(event) }
                Button("Add follow-up") { actions.addFollowUp(event) }
            }
            .help("\(event.title), \(event.time) · \(event.calendar)")
            .accessibilityLabel("\(event.title), \(Clock.hhmm(event.start)) to \(Clock.hhmm(event.end))")
    }
}

struct EventActions {
    let open: (DayEvent) -> Void
    let takeNotes: (DayEvent) -> Void
    let addFollowUp: (DayEvent) -> Void
}
