import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("A ping from a heartbeat's cron records it up, and an unknown token is a 404")
func heartbeatPing() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("cron@vigie.test", in: repo)
        var heartbeat = Monitor()
        heartbeat.organizationId = try await organization(of: owner, in: repo)
        heartbeat.name = "Backups"
        heartbeat.url = ""
        heartbeat.kind = "heartbeat"
        heartbeat.periodMinutes = 60
        heartbeat.pingToken = "abc123"
        let backups = try await repo.insert(heartbeat)
        let app = try await TestApp(Vigie.self, repository: repo)

        // No session and no CSRF token: a cron calls it with curl.
        let response = try await app.get("/ping/abc123")
        #expect(response.status.code == 200)
        #expect(response.text == "ok")
        #expect(try await repo.get(Monitor.self, id: backups.id)?.lastStatus == "up")
        let checks = try await repo.query(Check.self).where { $0.monitorId == backups.id }.all()
        #expect(checks.map(\.status) == ["up"])
        #expect(checks.map(\.latencyMs) == [nil])

        #expect(try await app.get("/ping/unknown").status.code == 404)
        await app.shutdown()
    }
}

@Test("Only HTTP pages load checks for the latency chart")
func latencyHistoryOnMonitorPages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("history@vigie.test", in: repo)
        let context = try await monitors(of: owner, in: repo)
        let changes = try FormValues([
            "name": "Backups", "kind": "heartbeat", "url": "", "periodMinutes": "60",
        ]).decode(Monitor.editable)
        let heartbeat = try await context.create(changes)
        let site = try await makeMonitor("Site", for: owner, in: repo)
        for monitor in [heartbeat, site] {
            var check = Check()
            check.monitorId = monitor.id
            check.status = "up"
            check.latencyMs = monitor.isHeartbeat ? nil : 42
            _ = try await repo.insert(check)
        }

        for monitor in [heartbeat, site] {
            let session = try await connect(
                MonitorLive(), at: "/monitors/\(monitor.id)", as: owner, in: context.organizationId, repo: repo,
                parameters: ["id": monitor.id.uuidString]
            )
            let html = await session.html
            #expect(html.contains("latency-chart") == !monitor.isHeartbeat)
            #expect(html.contains("Median 42 ms, peak 42 ms") == !monitor.isHeartbeat)
            await session.close()
        }
    }
}

@Test("A heartbeat needs a period it can promise, and no URL")
func heartbeatValidation() async throws {
    func changes(_ values: [String: String]) throws -> Changes<Monitor> {
        // The form sends its hidden URL field too, empty.
        try FormValues(["name": "Backups", "kind": "heartbeat", "url": ""].merging(values) { $1 }).decode(Monitor.editable)
    }
    _ = try await Monitor.validate(changes(["periodMinutes": "60"]))
    let missing = await #expect(throws: ValidationErrors.self) { try await Monitor.validate(changes([:])) }
    #expect(missing?["periodMinutes"].isEmpty == false)
    #expect(missing?["url"].isEmpty == true)
    await #expect(throws: ValidationErrors.self) { try await Monitor.validate(changes(["periodMinutes": "7"])) }
    await #expect(throws: ValidationErrors.self) { try await Monitor.validate(changes(["kind": "ftp", "url": "https://example.com"])) }
}

@Test("Every new monitor gets its own ping token, and only a heartbeat answers its ping")
func pingTokens() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("cron@vigie.test", in: repo)
        let changes = try FormValues(["name": "Backups", "kind": "heartbeat", "url": "", "periodMinutes": "60"]).decode(Monitor.editable)
        let backups = try await monitors(of: owner, in: repo).create(changes)
        let site = try await makeMonitor("Site", for: owner, in: repo)
        #expect(backups.isHeartbeat)
        #expect(backups.periodMinutes == 60)
        let token = try #require(backups.pingToken)
        #expect(token.count == 32 && token.allSatisfy(\.isHexDigit))
        let siteToken = try #require(site.pingToken)
        #expect(siteToken != token)

        let app = try await TestApp(Vigie.self, repository: repo)
        #expect(try await app.get("/ping/\(token)").status.code == 200)
        // An HTTP check has a token too, but Vigie fetches its URL: a ping would mean nothing.
        #expect(try await app.get("/ping/\(siteToken)").status.code == 404)
        await app.shutdown()
    }
}

@Test("A heartbeat's page shows the line for its cron job, and no latency chart")
func heartbeatPage() {
    var monitor = Monitor()
    monitor.name = "Backups"
    monitor.kind = "heartbeat"
    monitor.periodMinutes = 60
    monitor.pingToken = "abc123"
    monitor.createdAt = .now
    let html = MonitorShowView(monitor: monitor, incidents: []).render().html
    #expect(html.contains("curl -fsS --retry 3 "))
    #expect(html.contains("/ping/abc123"))
    #expect(html.contains("a ping every 60 min"))
    #expect(html.contains("After 1 h 6 min without a ping"))
    #expect(!html.contains("latency-chart"))
}

@Test("A user adds a heartbeat through the form, gets its cron line, and the cron pings it")
func heartbeatThroughTheForms() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let ada = app.browser()
        let register = try await ada.get("/auth/register")
        _ = try await ada.post("/auth/register", form: [
            "name": "Test person", "email": "cron@vigie.test", "password": "a-long-password", "organization": "Acme", "_csrf_token": csrf(register),
        ])

        // The form starts on an HTTP check, every hour for a heartbeat; CSS shows one field or the other.
        let new = try await ada.get("/monitors/new")
        #expect(new.text.contains(#"<option value="http" selected>HTTP check</option>"#))
        #expect(new.text.contains(#"<option value="60" selected>Every hour</option>"#))
        #expect(new.text.contains(#"class="field http-only""#) && new.text.contains(#"class="field heartbeat-only""#))

        // The browser sends the hidden URL field too, empty.
        let created = try await ada.post("/monitors", form: [
            "name": "Backups", "kind": "heartbeat", "url": "", "periodMinutes": "60", "webhookUrl": "",
            "_csrf_token": csrf(new),
        ])
        let location = try #require(created.header("Location"))
        let show = try await ada.get(location).text
        #expect(show.contains("curl -fsS --retry 3 "))
        #expect(show.contains("a ping every 60 min"))
        #expect(!show.contains("latency-chart"))
        let token = try #require(show.firstMatch(of: #/ping/([0-9a-f]{32})/#)?.1)

        // The edit page keeps its type and its period, and sends the URL it hides.
        let edit = try await ada.get(location + "/edit").text
        #expect(edit.contains(#"<input type="hidden" name="kind" value="heartbeat">"#))
        #expect(edit.contains(#"<input type="hidden" name="url" value="">"#))
        #expect(edit.contains(#"<option value="60" selected>Every hour</option>"#))

        #expect(try await app.get("/ping/\(token)").text == "ok")
        #expect(try await repo.query(Monitor.self).where { $0.name == "Backups" }.all().first?.lastStatus == "up")
        await app.shutdown()
    }
}

@Test("The minute's job takes a silent heartbeat down, alerts its owner once, and a ping brings it back")
func heartbeatGoesSilent() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("cron@vigie.test", in: repo)
        var heartbeat = Monitor()
        heartbeat.organizationId = try await organization(of: owner, in: repo)
        heartbeat.name = "Backups"
        heartbeat.url = ""
        heartbeat.kind = "heartbeat"
        heartbeat.periodMinutes = 60
        heartbeat.pingToken = "silent"
        // Its last ping, 2 hours ago, is past its 66-minute deadline.
        heartbeat.lastStatus = "up"
        heartbeat.lastCheckedAt = .now.addingTimeInterval(-2 * 3600)
        let backups = try await repo.insert(heartbeat)
        let app = try await TestApp(Vigie.self, repository: repo)

        try await app.jobs.triggerScheduled(CheckAllMonitorsJob.self)
        let silent = try #require(try await repo.get(Monitor.self, id: backups.id))
        #expect(silent.lastStatus == "down")
        // Its last check is still its last ping, which its page shows.
        #expect(try #require(silent.lastCheckedAt) < .now.addingTimeInterval(-3600))
        let emails = await app.mailbox.sentEmails
        #expect(emails.map(\.subject) == ["Backups is down"])
        #expect(emails.first?.body.hasPrefix("Backups (a ping every 60 min) went from up to down.\nReason: No ping for ") == true)
        #expect(try await repo.query(Incident.self).where { $0.monitorId == backups.id }.all().count == 1)

        // A minute later it's still silent: no second down check, no second mail.
        try await app.jobs.triggerScheduled(CheckAllMonitorsJob.self)
        let checks = try await repo.query(Check.self).where { $0.monitorId == backups.id }.all()
        #expect(checks.map(\.status) == ["down"])
        #expect(await app.mailbox.sentEmails.count == 1)

        // The cron runs again: the heartbeat is back up and its incident closes.
        _ = try await app.get("/ping/silent")
        #expect(try await repo.get(Monitor.self, id: backups.id)?.lastStatus == "up")
        #expect(await app.mailbox.sentEmails.map(\.subject) == ["Backups is down", "Backups is up"])
        let incident = try await repo.query(Incident.self).where { $0.monitorId == backups.id }.all().first
        #expect(incident?.endedAt != nil)
        await app.shutdown()
    }
}

@Suite("Heartbeats")
struct HeartbeatTests {
    let start = Date(timeIntervalSince1970: 0)

    /// A heartbeat created at `start`, expected every `minutes`, last pinged at `lastPing`.
    private func heartbeat(every minutes: Int?, lastPing: Date? = nil) -> Monitor {
        var monitor = Monitor()
        monitor.kind = "heartbeat"
        monitor.periodMinutes = minutes
        monitor.createdAt = start
        monitor.lastCheckedAt = lastPing
        return monitor
    }

    @Test("A heartbeat is late after its period, plus a tenth of it and at least a minute")
    func deadline() {
        #expect(heartbeat(every: 5).deadline == start.addingTimeInterval(6 * 60))
        #expect(heartbeat(every: 60).deadline == start.addingTimeInterval(66 * 60))
        // A ping moves the deadline: it counts from the last ping, not from the creation.
        #expect(heartbeat(every: 5, lastPing: start.addingTimeInterval(10 * 60)).deadline == start.addingTimeInterval(16 * 60))
    }

    @Test("A heartbeat misses its ping once past its deadline, and goes down only once")
    func missedPing() {
        var backups = heartbeat(every: 5)
        backups.lastStatus = "up"
        #expect(!backups.missedPing(at: start.addingTimeInterval(6 * 60)))
        #expect(backups.missedPing(at: start.addingTimeInterval(6 * 60 + 1)))
        // Already down: the outage has its down check, so the job waits for the next ping.
        backups.lastStatus = "down"
        #expect(!backups.missedPing(at: start.addingTimeInterval(60 * 60)))
    }

    @Test("An alert names the URL, or the period a heartbeat's cron promised")
    func target() {
        var monitor = heartbeat(every: 60)
        #expect(monitor.target == "a ping every 60 min")
        monitor.kind = "http"
        monitor.url = "https://example.com"
        #expect(monitor.target == "https://example.com")
    }

    @Test("An HTTP monitor has no deadline")
    func httpHasNoDeadline() {
        var monitor = heartbeat(every: 5)
        monitor.kind = "http"
        #expect(!monitor.isHeartbeat)
        #expect(monitor.deadline == nil)
    }
}
