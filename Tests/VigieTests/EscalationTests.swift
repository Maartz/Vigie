import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme: Ada administers it, Rex responds unless `responder` is false. Shop just went down,
/// on a queue that keeps its jobs instead of running them.
private struct Outage {
    let ada: User
    let rex: User
    let acme: Organization
    let shop: Monitor
    let incident: Incident
    let jobs: InMemoryJobQueue
    let repo: any Repo

    init(_ repo: any Repo, responder: Bool = true) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        acme = try await makeOrganization("Acme", admin: ada, in: repo)
        rex = try await makeUser("rex@vigie.test", in: repo)
        if responder {
            try await addMember(rex, to: acme, role: .responder, in: repo)
        }
        // Locals: #require's closures can't capture self before init ends.
        let monitor = try await makeMonitor("Shop", for: ada, in: repo)
        let monitorId = monitor.id
        shop = monitor
        let queue = InMemoryJobQueue(runInline: false)
        jobs = queue
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: queue)
        try await uptime.record("up", latency: 30, for: monitor)
        try await uptime.record("down", for: #require(try await repo.get(Monitor.self, id: monitorId)))
        incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first())
    }

    /// `minutes` after the incident opened.
    func after(_ minutes: Double) -> Date {
        incident.startedAt.addingTimeInterval(minutes * 60)
    }

    func escalate(at date: Date, mailer: TestDelivery) async throws -> Escalation.Outcome {
        try await Escalation.escalate(incident.id, now: date, repo: repo, mailer: mailer, jobs: nil)
    }

    func room(as user: User) async throws -> LiveSession<Connected<IncidentLive>> {
        try await connect(
            IncidentLive(), at: "/incidents/\(incident.id)", as: user, in: acme.id, repo: repo,
            parameters: ["id": incident.id.uuidString]
        )
    }

    func feed() async throws -> [IncidentEntry] {
        try await IncidentLog.entries(of: incident.id, in: repo)
    }

    func record(_ status: String) async throws {
        try await UptimeContext(repo: repo, mailer: TestDelivery(), jobs: jobs)
            .record(status, latency: status == "up" ? 30 : nil, for: #require(try await repo.get(Monitor.self, id: shop.id)))
    }
}

@Test("An incident nobody takes alerts the admins once its delay has passed, and only once")
func unclaimedIncidentEscalates() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        // The opening queued the job, delayed by the organization's 15 minutes.
        let pending = outage.jobs.pending(EscalateIncidentJob.self)
        #expect(pending.map(\.parameters.incidentId) == [outage.incident.id])
        let delay = try #require(pending.first?.options.delay)
        #expect(delay > .seconds(14 * 60) && delay <= .seconds(15 * 60))
        #expect(try await outage.room(as: outage.rex).html.contains("Vigie alerts the admins at"))

        let mailer = TestDelivery()
        #expect(try await outage.escalate(at: outage.after(14), mailer: mailer) == .notYet)
        #expect(await mailer.sentEmails.isEmpty)

        #expect(try await outage.escalate(at: outage.after(15), mailer: mailer) == .escalated)
        let sent = await mailer.sentEmails
        #expect(sent.map(\.to) == ["ada@vigie.test"])
        let mail = try #require(sent.first)
        #expect(mail.subject == "Nobody has taken the Shop incident")
        #expect(mail.body.contains("and nobody has taken its incident in 15 min."))
        #expect(mail.body.contains("Responders alerted: rex@vigie.test."))
        #expect(mail.body.hasSuffix("/incidents/\(outage.incident.id)"))

        let feed = try await outage.feed()
        let escalated = try #require(feed.first { $0.kind == .escalated })
        #expect(escalated.byVigie)
        #expect(escalated.body == "Nobody took the incident within 15 min. Vigie alerts the admins.")
        #expect(feed.last?.body == "Mail delivered to ada@vigie.test")

        // The room says it, and stops announcing it.
        let room = try await outage.room(as: outage.rex)
        #expect(await room.html.contains("Nobody took the incident within 15 min. Vigie alerts the admins."))
        #expect(await room.html.contains("tl-item escalated"))
        #expect(await !room.html.contains("Vigie alerts the admins at"))

        // Once per incident.
        #expect(try await outage.escalate(at: outage.after(60), mailer: mailer) == .notNeeded)
        #expect(await mailer.sentEmails.count == 1)
    }
}

@Test("A taken incident, or one in an organization that doesn't escalate, alerts nobody")
func takenOrOffDoesntEscalate() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let mailer = TestDelivery()
        let rex = try #require(try await Member.of(outage.rex, in: outage.acme.id, repo: repo))
        try await IncidentsContext(member: rex, repo: repo).take(outage.incident.id)
        #expect(try await outage.escalate(at: outage.after(20), mailer: mailer) == .notNeeded)
        #expect(try await outage.room(as: outage.rex).html.contains(/class="who-big"><span class="av" aria-hidden="true">[A-Z?]+<\/span><span><span class="addr" title="You">You</))

        let ada = try #require(try await Member.of(outage.ada, in: outage.acme.id, repo: repo))
        let blog = try await makeMonitor("Blog", for: outage.ada, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: outage.jobs)
        try await uptime.record("up", latency: 30, for: blog)
        try await uptime.record("down", for: #require(try await repo.get(Monitor.self, id: blog.id)))
        let down = try #require(try await repo.query(Incident.self).where { $0.monitorId == blog.id }.first())
        try await OrganizationsContext(repo: repo).setEscalation(outage.acme.id, to: nil, by: ada, jobs: nil)
        let later = down.startedAt.addingTimeInterval(20 * 60)
        #expect(try await Escalation.escalate(down.id, now: later, repo: repo, mailer: mailer, jobs: nil) == .notNeeded)
        #expect(await mailer.sentEmails.isEmpty)

        // With escalation off, nothing waits for it, and nothing new is queued.
        let queued = outage.jobs.pending(EscalateIncidentJob.self).count
        try await uptime.record("up", latency: 30, for: #require(try await repo.get(Monitor.self, id: blog.id)))
        try await uptime.record("down", for: #require(try await repo.get(Monitor.self, id: blog.id)))
        #expect(outage.jobs.pending(EscalateIncidentJob.self).count == queued)
    }
}

@Test("A recovered incident doesn't escalate; going down again after its delay escalates at once")
func relapseEscalatesAtOnce() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let mailer = TestDelivery()
        try await outage.record("up")
        #expect(try await outage.escalate(at: outage.after(20), mailer: mailer) == .notNeeded)

        // It opened 20 minutes ago, nobody took it, and the monitor goes down again.
        _ = try await repo.update(Incident.self, id: outage.incident.id, Changes<Incident>()
            .setting(\.startedAt, to: Date.now.addingTimeInterval(-20 * 60)))
        try await outage.record("down")
        let pending = outage.jobs.pending(EscalateIncidentJob.self)
        #expect(pending.count == 2)
        #expect(pending.last?.options.delay == .zero)
        #expect(try await Escalation.escalate(outage.incident.id, repo: repo, mailer: mailer, jobs: nil) == .escalated)
        #expect(await mailer.sentEmails.map(\.to) == ["ada@vigie.test"])
    }
}

@Test("Without a responder, the admins learn that nobody got the alert")
func escalationWithoutResponder() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo, responder: false)
        let mailer = TestDelivery()
        #expect(try await outage.escalate(at: outage.after(15), mailer: mailer) == .escalated)
        let mail = try #require(await mailer.sentEmails.first)
        #expect(mail.body.contains("Acme has no responder: nobody got the alert."))
    }
}

@Test("Admins set the delay, in the audit log; incidents waiting follow the new one")
func adminsSetTheDelay() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        func open(_ url: String, as user: User) async throws -> LiveSession<Connected<OrganizationLive>> {
            try await connect(OrganizationLive(), at: url, as: user, in: outage.acme.id, repo: repo)
        }

        // A responder reads the rule, without the control or the modal.
        let responder = try await open("/organization/escalation?escalation", as: outage.rex)
        #expect(await responder.html.contains("within 15 minutes of its opening"))
        #expect(await !responder.html.contains("Alert the admins after"))
        let rex = try #require(try await Member.of(outage.rex, in: outage.acme.id, repo: repo))
        await #expect(throws: NexusHTTPError.self) {
            try await OrganizationsContext(repo: repo).setEscalation(outage.acme.id, to: 5, by: rex, jobs: nil)
        }

        let admin = try await open("/organization/escalation?escalation", as: outage.ada)
        #expect(await admin.html.contains("Alert the admins after"))
        _ = try await admin.handle(LiveEvent(name: "escalation", values: ["minutes": ["7"]]))
        #expect(await admin.html.contains("Choose one of the delays"))
        let saved = try await admin.handle(LiveEvent(name: "escalation", values: ["minutes": ["30"]]))
        #expect(saved.navigation == LiveNavigation(kind: .patch, url: "/organization/escalation"))
        #expect(await admin.html.contains("within 30 minutes of its opening"))
        #expect(try await repo.get(Organization.self, id: outage.acme.id)?.escalationMinutes == 30)

        let changes = try await repo.query(AuditEvent.self)
            .where { $0.organizationId == outage.acme.id && $0.action == "organization.escalation_changed" }
            .orderBy(\.id, .asc).all()
        #expect(changes.map(\.details) == [#"{"escalation":"15 min → 30 min"}"#])

        let off = try await open("/organization/escalation?escalation", as: outage.ada)
        _ = try await off.handle(LiveEvent(name: "escalation", values: ["minutes": ["off"]]))
        #expect(await off.html.contains("Off: Vigie never alerts the admins"))

        // Back on, the waiting incident gets a job on the new delay, counted from its opening.
        let jobs = InMemoryJobQueue(runInline: false)
        let ada = try #require(try await Member.of(outage.ada, in: outage.acme.id, repo: repo))
        try await OrganizationsContext(repo: repo).setEscalation(outage.acme.id, to: 60, by: ada, jobs: jobs)
        let rearmed = jobs.pending(EscalateIncidentJob.self)
        #expect(rearmed.map(\.parameters.incidentId) == [outage.incident.id])
        let delay = try #require(rearmed.first?.options.delay)
        #expect(delay > .seconds(59 * 60) && delay <= .seconds(60 * 60))
        #expect(try await repo.query(AuditEvent.self)
            .where { $0.organizationId == outage.acme.id && $0.action == "organization.escalation_changed" }
            .all().count == 3)
    }
}

@Test("An incident whose escalation job never ran still escalates, at the next minute's sweep")
func sweepCatchesLostEscalations() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let mailer = TestDelivery()
        // Before the shortest delay, the sweep doesn't even look at it.
        #expect(try await Escalation.overdue(now: outage.after(4), repo: repo).isEmpty)
        // Past 5 minutes it looks, but 15 haven't passed.
        #expect(try await Escalation.overdue(now: outage.after(10), repo: repo) == [outage.incident.id])
        #expect(try await Escalation.sweep(now: outage.after(10), repo: repo, mailer: mailer, jobs: nil).isEmpty)
        #expect(await mailer.sentEmails.isEmpty)

        // The job was lost: the sweep alerts the admins, once.
        #expect(try await Escalation.sweep(now: outage.after(16), repo: repo, mailer: mailer, jobs: nil) == [outage.incident.id])
        #expect(await mailer.sentEmails.map(\.to) == ["ada@vigie.test"])
        #expect(try await Escalation.overdue(now: outage.after(17), repo: repo).isEmpty)
        #expect(try await Escalation.sweep(now: outage.after(17), repo: repo, mailer: mailer, jobs: nil).isEmpty)
        #expect(await mailer.sentEmails.count == 1)
    }
}

@Test("The sweep leaves alone an incident someone took")
func sweepSkipsTakenIncidents() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        try await IncidentsContext(member: #require(try await Member.of(outage.rex, in: outage.acme.id, repo: repo)), repo: repo)
            .take(outage.incident.id)
        #expect(try await Escalation.overdue(now: outage.after(20), repo: repo).isEmpty)
    }
}
