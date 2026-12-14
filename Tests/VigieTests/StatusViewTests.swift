import Foundation
import Testing
@testable import Vigie

/// What the public status page says, read straight from its view struct:
/// no database, no request, no HTML.
@Suite("The public status page's wording")
struct StatusViewTests {
    /// A monitor whose checks ran `minutesAgo` minutes ago, oldest first.
    private func site(_ name: String, latency: Int? = nil, checks: [(status: String, minutesAgo: Double)]) -> MonitorHistory {
        var monitor = Monitor()
        monitor.id = UUID()
        monitor.name = name
        monitor.lastStatus = checks.last?.status
        monitor.lastLatencyMs = latency
        let history = checks.map { status, minutesAgo in
            var check = Check()
            check.id = UUID()
            check.status = status
            check.createdAt = .now.addingTimeInterval(-minutesAgo * 60)
            return check
        }
        return MonitorHistory(monitor: monitor, checks: history)
    }

    private func view(_ monitors: [MonitorHistory]) -> StatusLiveView {
        StatusLiveView(page: StatusPage(organization: Organization(), monitors: monitors, ongoing: [], past: []))
    }

    @Test func everythingUp() {
        let view = view([
            site("Blog", latency: 86, checks: [("up", 2), ("up", 1)]),
            site("API", latency: 120, checks: [("up", 1)]),
        ])
        #expect(view.kicker == "All systems operational")
        #expect(view.headline == "Everything is up.")
        #expect(view.heroClass == "status-hero")
        #expect(view.detail(view.monitors[0]) == "86 ms")
    }

    @Test func oneDownNamesItAndSaysForHowLong() {
        let view = view([
            site("Blog", latency: 86, checks: [("up", 1)]),
            // Up, then down for the last 12 minutes.
            site("API", checks: [("up", 14), ("down", 12.2), ("down", 6), ("down", 1)]),
        ])
        #expect(view.kicker == "Partial outage")
        #expect(view.headline == "API is down. Everything else is up.")
        #expect(view.heroClass == "status-hero down")
        #expect(view.summary == "Down for 12 min. This page updates on its own when it recovers.")
        #expect(view.detail(view.monitors[1]) == "for 12 min")
    }

    @Test func everythingDown() {
        let view = view([
            site("Blog", checks: [("down", 1)]),
            site("API", checks: [("down", 1)]),
        ])
        #expect(view.kicker == "Major outage")
        #expect(view.headline == "2 services are down.")
        #expect(view.summary == "This page updates on its own when they recover.")
    }

    @Test func nothingWatched() {
        let view = view([])
        #expect(view.kicker == "No monitors yet")
        #expect(view.headline == "Nothing is watched here yet.")
    }

    @Test func durationsAreRelative() {
        #expect(Date.now.addingTimeInterval(-10).elapsed == "1 min")
        #expect(Date.now.addingTimeInterval(-125 * 60).elapsed == "2 h 5 min")

        let start = Date(timeIntervalSince1970: 0)
        #expect(start.elapsed(until: start.addingTimeInterval(30)) == "1 min")
        #expect(start.elapsed(until: start.addingTimeInterval(61 * 60)) == "1 h 1 min")
    }
}
