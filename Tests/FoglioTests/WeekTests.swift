import Foundation
@testable import FoglioCore

func calendarLabelTests() {
    func event(startingIn minutes: Int, lasting: Int = 30, at location: String = "No location") -> DayEvent {
        let start = Date().addingTimeInterval(Double(minutes) * 60)
        return DayEvent(
            id: "x", title: "Standup", start: start,
            end: start.addingTimeInterval(Double(lasting) * 60),
            location: location, organizer: "You", attendees: [], calendar: "Work"
        )
    }

    Check.suite("Calendar events — relative labels") {
        Check.equal(event(startingIn: 25).relative, "in 25 min", "upcoming reads in minutes")
        Check.equal(event(startingIn: 120).relative, "in 2h", "a round hour drops the minutes")
        Check.equal(event(startingIn: 90).relative, "in 1h 30m", "otherwise both are shown")
        Check.equal(event(startingIn: 0).relative, "now", "a meeting starting now says so")
        Check.expect(
            event(startingIn: -10).relative.hasPrefix("started "),
            "one in progress says how long ago it began"
        )
        Check.equal(event(startingIn: -120, lasting: 30).relative, "", "a finished meeting says nothing")
        Check.expect(event(startingIn: -120, lasting: 30).isPast, "and is marked past")
    }

    Check.suite("Calendar — the Join link") {
        Check.expect(event(startingIn: 5, at: "https://zoom.us.example.org").joinURL == nil,
                     "a meeting provider in an unrelated hostname does not enable Join")
        Check.expect(event(startingIn: 5, at: "https://team.zoom.us/j/123").joinURL != nil,
                     "a meeting provider subdomain supports Join")
        // Only offer Join when there's somewhere to go; a dead button is worse
        // than no button.
        Check.expect(
            event(startingIn: 5, at: "https://meet.google.com/abc-defg-hij").joinURL != nil,
            "a Google Meet link is offered"
        )
        Check.expect(
            event(startingIn: 5, at: "Join at https://zoom.us/j/123 please").joinURL != nil,
            "a Zoom link is found inside surrounding text"
        )
        Check.expect(
            event(startingIn: 5, at: "Meeting room 4B").joinURL == nil,
            "a physical room offers no Join"
        )
        Check.expect(
            event(startingIn: 5, at: "https://example.com/notes").joinURL == nil,
            "an unrelated link is not treated as a conference"
        )
        Check.expect(
            event(startingIn: 5, at: "No location").joinURL == nil,
            "no location offers no Join"
        )
    }
}
