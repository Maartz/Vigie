import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme: Ada administers it, Rex responds, Olive observes. Shop answers.
private struct Shop {
    let ada: User
    let rex: User
    let olive: User
    let acme: Organization
    let monitor: Monitor
    let mailer = TestDelivery()
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        acme = try await makeOrganization("Acme", admin: ada, in: repo)
        rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)
        monitor = try await makeMonitor("Shop", for: ada, in: repo)
        try await record("up")
    }

    func record(_ status: String) async throws {
        let current = try #require(try await repo.get(Monitor.self, id: monitor.id))
        try await UptimeContext(repo: repo, mailer: mailer, jobs: nil).record(status, latency: status == "up" ? 30 : nil, for: current)
    }

    func maintenance(as user: User) async throws -> MaintenanceContext {
        try await MaintenanceContext(member: #require(Member.of(user, in: acme.id, repo: repo)), repo: repo)
    }

    /// A window from now, as Rex schedules it.
    @discardableResult
    func startMaintenance(minutes: Int = 60, reason: String = "Database upgrade") async throws -> MaintenanceWindow {
        try await maintenance(as: rex).schedule(monitor.id, startsAt: .now, minutes: minutes, reason: reason)
    }

    /// Moves a window that's over into the past: it ended `ago` seconds ago.
    func endWindow(_ window: MaintenanceWindow, ago: TimeInterval) async throws {
        let end = Date.now.addingTimeInterval(-ago)
        _ = try await repo.update(MaintenanceWindow.self, id: window.id, Changes<MaintenanceWindow>()
            .setting(\.startsAt, to: end.addingTimeInterval(-3600))
            .setting(\.endsAt, to: end))
    }

    func current() async throws -> Monitor {
        try #require(try await repo.get(Monitor.self, id: monitor.id))
    }

    func incidents() async throws -> [Incident] {
        let id = monitor.id
        return try await repo.query(Incident.self).where { $0.monitorId == id }.all()
    }

    func lastCheck() async throws -> Check? {
        let id = monitor.id
        return try await repo.query(Check.self).where { $0.monitorId == id }.orderBy(\.createdAt, .desc).first()
    }

    func trail(_ action: String) async throws -> [AuditEvent] {
        let organizationId = acme.id
        return try await repo.query(AuditEvent.self)
            .where { $0.organizationId == organizationId && $0.action == action }
            .orderBy(\.id, .asc).all()
    }

    func page(_ url: String? = nil, as user: User) async throws -> LiveSession<Connected<MonitorLive>> {
        try await connect(
            MonitorLive(), at: url ?? "/monitors/\(monitor.id)", as: user, in: acme.id, repo: repo,
            parameters: ["id": monitor.id.uuidString]
        )
    }
}

@Test("During maintenance a failure opens nothing and alerts nobody; after it, a site still down alerts")
func maintenanceSilencesFailures() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let window = try await shop.startMaintenance()
        let scheduled = try #require(try await shop.trail("maintenance.scheduled").first)
        #expect(scheduled.actorEmail == "rex@vigie.test")
        #expect(scheduled.reason == "Database upgrade")
        #expect(scheduled.details.contains("\"monitor\":\"Shop\""))

        try await shop.record("down")
        #expect(try await shop.current().lastStatus == "maintenance")
        #expect(try await shop.lastCheck()?.status == "maintenance")
        try await shop.record("up")
        #expect(try await shop.lastCheck()?.status == "up")
        #expect(try await shop.current().lastStatus == "maintenance")
        #expect(try await shop.incidents().isEmpty)
        #expect(await shop.mailer.sentEmails.isEmpty)

        // Ended early, on a site that's down: a failure waits two minutes, then the next
        // check opens the incident and alerts.
        try await shop.maintenance(as: shop.rex).cancel(window.id)
        #expect(try await shop.trail("maintenance.ended").count == 1)
        try await shop.record("down")
        #expect(try await shop.incidents().isEmpty)
        try await shop.endWindow(window, ago: MaintenanceContext.settle + 60)
        try await shop.record("down")
        #expect(try await shop.incidents().count == 1)
        let alert = try #require(await shop.mailer.sentEmails.first)
        #expect(alert.to == "rex@vigie.test")
        #expect(alert.subject == "Shop is down")
        #expect(alert.body.contains("Shop (http://127.0.0.1:9) is down after its maintenance window."))
    }
}

@Test("A window that ends on a site that answers is no news")
func maintenanceEndsQuietly() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let window = try await shop.startMaintenance()
        try await shop.record("down")
        try await shop.maintenance(as: shop.ada).cancel(window.id)
        try await shop.record("up")
        #expect(try await shop.current().lastStatus == "up")
        #expect(try await shop.incidents().isEmpty)
        #expect(await shop.mailer.sentEmails.isEmpty)
    }
}

@Test("An incident open before maintenance recovers quietly during it, and a site still down keeps its incident")
func incidentAcrossMaintenance() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        try await shop.record("down")
        let incident = try #require(try await shop.incidents().first)
        #expect(await shop.mailer.sentEmails.count == 1)

        // Still down through the window and after it: the same incident, and one more alert.
        let first = try await shop.startMaintenance()
        try await shop.record("down")
        try await shop.maintenance(as: shop.rex).cancel(first.id)
        try await shop.endWindow(first, ago: MaintenanceContext.settle + 60)
        try await shop.record("down")
        #expect(try await shop.incidents().map(\.id) == [incident.id])
        let after = try #require(await shop.mailer.sentEmails.last)
        #expect(after.body.contains("is down after its maintenance window"))
        #expect(after.body.hasSuffix("/incidents/\(incident.id)"))

        // Answering during the next window recovers it, without a mail, and so does the end.
        let sent = await shop.mailer.sentEmails.count
        let second = try await shop.startMaintenance()
        try await shop.record("up")
        #expect(try await shop.incidents().first?.isRecovered == true)
        #expect(try await IncidentLog.entries(of: incident.id, in: repo).last?.kind == .recovered)
        try await shop.maintenance(as: shop.rex).cancel(second.id)
        try await shop.record("up")
        #expect(await shop.mailer.sentEmails.count == sent)
    }
}

@Test("Scheduling checks the role, the reason, the duration, the start and overlaps; only a window not over can stop")
func schedulingRules() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let id = shop.monitor.id
        await #expect(throws: NexusHTTPError.self) {
            try await shop.maintenance(as: shop.olive).schedule(id, startsAt: .now, minutes: 60, reason: "Mine")
        }

        let rex = try await shop.maintenance(as: shop.rex)
        func refusal(_ startsAt: Date?, _ minutes: Int = 60, _ reason: String = "Upgrade") async -> [String] {
            let error = await #expect(throws: ValidationErrors.self) {
                try await rex.schedule(id, startsAt: startsAt, minutes: minutes, reason: reason)
            }
            return messages(error)
        }
        #expect(await refusal(.now, 60, "  ") == ["Give the reason"])
        #expect(await refusal(.now, 60, String(repeating: "a", count: 201)) == ["Keep the reason under 200 characters"])
        #expect(await refusal(.now, 7) == ["Choose a duration"])
        #expect(await refusal(nil) == ["Pick when it starts"])
        #expect(await refusal(.now.addingTimeInterval(-3600)) == ["Start it now or later"])
        #expect(await refusal(.now.addingTimeInterval(91 * 86400)) == ["Start it within 90 days"])

        let tomorrow = Date.now.addingTimeInterval(86400)
        let planned = try await rex.schedule(id, startsAt: tomorrow, minutes: 120, reason: "Upgrade")
        #expect(await refusal(tomorrow.addingTimeInterval(3600)) == ["Shop already has a maintenance window then"])
        // Back to back is fine.
        let next = try await rex.schedule(id, startsAt: tomorrow.addingTimeInterval(7200), minutes: 15, reason: "Checks")

        // A planned window is cancelled: it goes, and the audit log keeps it.
        try await rex.cancel(planned.id)
        #expect(try await repo.get(MaintenanceWindow.self, id: planned.id) == nil)
        #expect(try await shop.trail("maintenance.cancelled").count == 1)
        #expect(try await repo.get(MaintenanceWindow.self, id: next.id) != nil)

        var past = MaintenanceWindow()
        past.monitorId = id
        past.startsAt = .now.addingTimeInterval(-7200)
        past.endsAt = .now.addingTimeInterval(-3600)
        past.reason = "Last week"
        past.createdBy = shop.rex.id
        let over = try await repo.insert(past)
        let error = await #expect(throws: ValidationErrors.self) { try await rex.cancel(over.id) }
        #expect(messages(error) == ["This maintenance window is over"])
    }
}

@Test("Checks that fail during maintenance don't count against uptime")
func uptimeLeavesOutMaintenance() {
    func check(_ status: String) -> Check {
        var check = Check()
        check.status = status
        return check
    }
    let history = MonitorHistory(monitor: Monitor(), checks: ["up", "maintenance", "maintenance", "down"].map(check))
    #expect(history.uptime == 50)
}

@Test("An escalation due during maintenance waits until two minutes after the window's end")
func escalationWaitsForMaintenance() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        try await shop.record("down")
        let incident = try #require(try await shop.incidents().first)
        let window = try await shop.startMaintenance(minutes: 60)
        let jobs = InMemoryJobQueue(runInline: false)
        let due = incident.startedAt.addingTimeInterval(15 * 60)
        let outcome = try await Escalation.escalate(incident.id, now: due, repo: repo, mailer: shop.mailer, jobs: jobs)
        let end = window.endsAt.addingTimeInterval(MaintenanceContext.settle)
        #expect(outcome == .paused(until: end))
        let delay = try #require(jobs.pending(EscalateIncidentJob.self).first?.options.delay)
        let expected = Duration.seconds(end.timeIntervalSince(due))
        #expect(delay > expected - .seconds(1) && delay < expected + .seconds(1))
        #expect(try await IncidentLog.entries(of: incident.id, in: repo).allSatisfy { $0.kind != .escalated })
    }
}

@Test("Responders schedule and end a window from the monitor's page; observers only read it")
func maintenanceOnTheMonitorPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let observer = try await shop.page("/monitors/\(shop.monitor.id)?maintenance", as: shop.olive)
        #expect(await observer.html.contains("Nothing planned."))
        #expect(await !observer.html.contains("Schedule maintenance on Shop"))
        #expect(await !observer.html.contains("?maintenance"))

        let page = try await shop.page("/monitors/\(shop.monitor.id)?maintenance", as: shop.rex)
        #expect(await page.html.contains("Schedule maintenance on Shop"))
        #expect(await page.html.contains(#"type="datetime-local""#))
        _ = try await page.handle(LiveEvent(name: "maintenance", values: [
            "starts_at": [MaintenanceContext.startField(.now)], "minutes": ["30"], "reason": [""],
        ]))
        #expect(await page.html.contains("Give the reason"))
        let saved = try await page.handle(LiveEvent(name: "maintenance", values: [
            "starts_at": [MaintenanceContext.startField(.now)], "minutes": ["30"], "reason": ["Deploying v2"],
        ]))
        #expect(saved.navigation == LiveNavigation(kind: .patch, url: "/monitors/\(shop.monitor.id)"))
        #expect(await page.html.contains("Deploying v2"))
        #expect(await page.html.contains("End now"))

        let window = try #require(try await repo.query(MaintenanceWindow.self).first())
        _ = try await page.handle(LiveEvent(name: "end-maintenance", values: ["id": [window.id.uuidString]]))
        #expect(await page.html.contains("Ended"))
        #expect(await !page.html.contains("End now"))
    }
}

@Test("Just after a window, a failure waits and Vigie checks again sooner; an answer ends the wait")
func failureJustAfterMaintenanceWaits() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let window = try await shop.startMaintenance()
        try await shop.record("down")
        try await shop.maintenance(as: shop.rex).cancel(window.id)

        let uptime = UptimeContext(repo: repo, mailer: shop.mailer, jobs: nil)
        // record says so, for CheckMonitorJob to check again in 20 seconds.
        #expect(try await uptime.record("down", for: shop.current()))
        #expect(try await shop.current().lastStatus == "maintenance")
        #expect(try await shop.lastCheck()?.status == "maintenance")
        #expect(try await shop.incidents().isEmpty)
        #expect(await shop.mailer.sentEmails.isEmpty)

        #expect(try await !uptime.record("up", latency: 30, for: shop.current()))
        #expect(try await shop.current().lastStatus == "up")
        #expect(try await shop.incidents().isEmpty)
        #expect(await shop.mailer.sentEmails.isEmpty)
    }
}

@Test("A window's end checks the monitor a second later: when it's due, or at once when ended early")
func windowEndChecks() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let jobs = InMemoryJobQueue(runInline: false)
        let rex = try #require(try await Member.of(shop.rex, in: shop.acme.id, repo: repo))
        let context = MaintenanceContext(member: rex, repo: repo, jobs: jobs)
        let now = Date.now
        let window = try await context.schedule(shop.monitor.id, startsAt: now, minutes: 30, reason: "Deploy", now: now)
        let atEnd = try #require(jobs.pending(CheckMonitorJob.self).first)
        let delay = try #require(atEnd.options.delay)
        #expect(delay > .seconds(30 * 60) && delay < .seconds(30 * 60 + 2))
        // The one check that may come again while the site starts.
        #expect(atEnd.parameters.rechecks == 0)

        try await context.cancel(window.id, now: now.addingTimeInterval(60))
        #expect(jobs.pending(CheckMonitorJob.self).map(\.options.delay).contains(.seconds(1)))
    }
}

@Test("After a window, a heartbeat's deadline counts from the window's end")
func heartbeatAfterMaintenance() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let shop = try await Shop(repo)
        let now = Date.now
        var heartbeat = Monitor()
        heartbeat.organizationId = shop.acme.id
        heartbeat.name = "Backups"
        heartbeat.url = ""
        heartbeat.kind = "heartbeat"
        heartbeat.periodMinutes = 5
        heartbeat.pingToken = "nightly"
        // Its job paused for the deploy: no ping for 20 minutes, the window's last 19.
        heartbeat.lastStatus = "maintenance"
        heartbeat.lastCheckedAt = now.addingTimeInterval(-20 * 60)
        let backups = try await repo.insert(heartbeat)
        let uptime = UptimeContext(repo: repo, mailer: shop.mailer, jobs: nil)
        #expect(try await uptime.missedPing(backups, at: now))

        var window = MaintenanceWindow()
        window.monitorId = backups.id
        window.startsAt = now.addingTimeInterval(-30 * 60)
        window.endsAt = now.addingTimeInterval(-60)
        window.reason = "Deploy"
        window.createdBy = shop.rex.id
        _ = try await repo.insert(window)
        // 5 minutes and a minute's grace from the window's end.
        #expect(try await !uptime.missedPing(backups, at: now))
        #expect(try await !uptime.missedPing(backups, at: now.addingTimeInterval(4 * 60)))
        #expect(try await uptime.missedPing(backups, at: now.addingTimeInterval(6 * 60)))
    }
}
