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

/// A meeting in the day and week views: its title, then its time below or, when
/// it is short, beside it.
struct EventBlock: View {
    let event: DayEvent
    let mark: Mark
    let size: CGSize
    @Environment(\.theme) private var theme

    private static let leading: CGFloat = 11
    private static let trailing: CGFloat = 5
    private static let vertical: CGFloat = 4

    /// How many lines the title may take above the time, or nil when there is
    /// only room for one line in all. A word that is wider than the block would
    /// be broken in the middle, so such a title is cut off on its first line.
    static func titleLines(_ title: String, in size: CGSize) -> Int? {
        let font = Typo.sansNSFont(Theme.TextSize.label.points, .semibold)
        let line = height(of: font), time = height(of: Typo.sansNSFont(Theme.TextSize.caption.points))
        let lines = Int((size.height - 2 * vertical - time) / line)
        guard lines > 0 else { return nil }
        let longest = title.split(whereSeparator: \.isWhitespace).map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return longest > size.width - leading - trailing ? 1 : lines
    }

    private static func height(of font: NSFont) -> CGFloat { (font.ascender - font.descender + font.leading).rounded(.up) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        let lines = Self.titleLines(event.title, in: size)
        Group {
            if let lines {
                VStack(alignment: .leading, spacing: 0) {
                    title.lineLimit(lines)
                    ViewThatFits(in: .horizontal) {
                        time(event.time)
                        time(Clock.hhmm(event.start))
                        // Beside other events there may be no room for a time.
                        Color.clear.frame(width: 0, height: 0)
                    }
                }.padding(.vertical, Self.vertical)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) { title.fixedSize(); time(Clock.hhmm(event.start)) }
                    title.lineLimit(1)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.leading, Self.leading).padding(.trailing, Self.trailing)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: lines == nil ? .leading : .topLeading)
        .background(mark.soft(theme).opacity(0.72))
        .overlay(alignment: .leading) { Capsule().fill(mark.vivid(theme)).frame(width: 3).padding(3) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(mark.vivid(theme).opacity(0.3)) }
        .opacity(event.isPast ? 0.65 : 1)
        // Outside the fade, so that the grid lines stop at a past event too.
        .background(theme.page, in: shape)
        .contentShape(shape)
    }

    private var title: some View {
        Text(event.title).font(Theme.font(.label, .semibold)).foregroundStyle(theme.text).truncationMode(.tail)
    }

    /// The color of the calendar would be too faint to read in a past event.
    private func time(_ text: String) -> some View {
        Text(text).font(Theme.font(.caption)).monospacedDigit().foregroundStyle(event.isPast ? theme.text : mark.color(theme)).lineLimit(1).fixedSize()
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
