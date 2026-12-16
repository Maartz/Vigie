import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme's team (`OnCallTeam`) with Rex, Sam and Léa in a weekly rotation that has Rex on
/// call now, and its "Payments webhooks" monitor, up.
private struct Paged {
    let acme: OnCallTeam
    let monitor: Monitor
    let repo: any Repo

    init(rotation: Bool = true, in repo: any Repo) async throws {
        self.repo = repo
        acme = try await OnCallTeam(in: repo)
        if rotation {
            try await acme.onCall(as: acme.ada, in: repo).save(
                cadence: .weekly, weekday: 2, minute: 540, timeZone: "Europe/Paris",
                members: [acme.rex.id, acme.sam.id, acme.lea.id]
            )
        }
        let created = try await makeMonitor("Payments webhooks", for: acme.ada, in: repo)
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("up", latency: 30, for: created)
        monitor = try await repo.getOrFail(Monitor.self, id: created.id)
    }

    /// Records `status` for the monitor as it is now; returns what was mailed.
    @discardableResult
    func record(_ status: String, failure: String? = nil) async throws -> [Email] {
        let mailer = TestDelivery()
        let current = try await repo.getOrFail(Monitor.self, id: monitor.id)
        try await UptimeContext(repo: repo, mailer: mailer).record(status, failure: failure, for: current)
        return await mailer.sentEmails
    }

    func incident() async throws -> Incident {
        let monitorId = monitor.id
        return try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first())
    }

    func texts() async throws -> [TextMessage] {
        try await repo.query(TextMessage.self).where { $0.direction == TextMessage.Direction.outgoing }.orderBy(\.createdAt, .asc).all()
    }

    func feed() async throws -> [IncidentEntry] {
        try await IncidentLog.entries(of: incident().id, in: repo)
    }
}

@Test("An incident mails and texts whoever is on call, and only them; the feed says so")
func incidentPagesWhoIsOnCall() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        let mails = try await paged.record("down", failure: "Connection refused")
        #expect(mails.map(\.to) == ["rex@acme.test"])

        let incident = try await paged.incident()
        let texts = try await paged.texts()
        #expect(texts.map(\.phone) == ["+33610000000"])
        let link = try Roost.url("/incidents/\(incident.id)")
        #expect(texts.first?.body == "Vigie: Payments webhooks is down (Connection refused). Reply 1 to take it. \(link)")
        #expect(try await paged.feed().contains { $0.kind == .alertDelivered && $0.body == "Texted Rex Alvarez at +33610000000" })

        let pages = try await repo.query(Page.self).all()
        #expect(pages.map(\.userId) == [paged.acme.rex.id])
        #expect(pages.map(\.incidentId) == [incident.id])
        #expect(pages.map(\.phone) == ["+33610000000"])
        #expect(try await repo.query(MonitorAlert.self).all().isEmpty)
    }
}

@Test("Coming back mails whoever is on call and whoever has the incident, without a text")
func recoveryMailsOnCallAndAssignee() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let sam = try #require(try await Member.of(paged.acme.sam, in: paged.acme.organization.id, repo: repo))
        try await IncidentsContext(member: sam, repo: repo).take(paged.incident().id)

        let mails = try await paged.record("up")
        #expect(Set(mails.map(\.to)) == ["rex@acme.test", "sam@acme.test"])
        #expect(try await paged.texts().count == 1)
    }
}

@Test("When the person on call can't be paged, every responder gets the mail, and the feed says why")
func unreachableOnCallFallsBackToResponders() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        let organizationId = paged.acme.organization.id, rexId = paged.acme.rex.id
        let membership = try #require(try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.userId == rexId }.first())
        _ = try await repo.update(Membership.self, id: membership.id, Changes<Membership>().setting(\.deactivatedAt, to: Date.now))

        let mails = try await paged.record("down", failure: "Connection refused")
        #expect(Set(mails.map(\.to)) == ["sam@acme.test", "lea@acme.test"])
        #expect(try await paged.texts().isEmpty)
        #expect(try await paged.feed().contains {
            $0.kind == .note && $0.body == "Rex Alvarez is on call but can't be paged: alerted every responder."
        })
    }
}

@Test("With a rotation, an incident nobody takes alerts every responder and admin, by mail and by text")
func escalationWithRotationAlertsEveryone() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let incident = try await paged.incident()
        let mailer = TestDelivery()
        let outcome = try await Escalation.escalate(
            incident.id, now: incident.startedAt.addingTimeInterval(16 * 60), repo: repo, mailer: mailer, jobs: nil
        )
        #expect(outcome == .escalated)
        #expect(Set(await mailer.sentEmails.map(\.to)) == ["ada@acme.test", "rex@acme.test", "sam@acme.test", "lea@acme.test"])
        // Rex's page, then one text to each confirmed number; Ada has none.
        let texts = try await paged.texts()
        #expect(texts.count == 4)
        #expect(Set(texts.dropFirst().map(\.phone)) == ["+33610000000", "+33610000001", "+33610000002"])
        #expect(texts.last?.body.hasPrefix("Vigie: nobody has taken the Payments webhooks incident in 15 min. Reply 1 to take it. ") == true)
        #expect(try await paged.feed().contains { $0.kind == .escalated && $0.body?.hasSuffix("Vigie alerts every responder and admin.") == true })

        // The war room still says whom Vigie paged first.
        let room = try await connect(
            IncidentLive(), at: "/incidents/\(incident.id)", as: paged.acme.owen, in: paged.acme.organization.id, repo: repo,
            parameters: ["id": incident.id.uuidString]
        )
        #expect(await room.html.contains("Paged Rex Alvarez"))
    }
}

@Test("Without a rotation, nothing texts and the responders get the mail, as before")
func noRotationNoText() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(rotation: false, in: repo)
        let mails = try await paged.record("down", failure: "Connection refused")
        #expect(Set(mails.map(\.to)) == ["rex@acme.test", "sam@acme.test", "lea@acme.test"])
        #expect(try await paged.texts().isEmpty)
        #expect(try await repo.query(Page.self).all().isEmpty)
    }
}

@Test("A text is ASCII and at most 160 characters before its link")
func textsAreASCIIAndShort() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        let name = "Café — paiements très longs à n'en plus finir, avec un nom qui ne tient jamais dans un seul SMS, vraiment jamais, même en abrégeant tout ce qui peut l être"
        _ = try await repo.update(Monitor.self, id: paged.monitor.id, Changes<Monitor>().setting(\.name, to: name))
        try await paged.record("down", failure: "Connection refused after 10 seconds of waiting for the TLS handshake to finish")
        let body = try #require(try await paged.texts().first?.body)
        let beforeLink = try #require(body.range(of: " http").map { String(body[..<$0.lowerBound]) })
        #expect(beforeLink.count <= 160)
        // The name stops at 40 characters, which leaves room for the failure.
        #expect(beforeLink.hasPrefix("Vigie: Cafe - paiements tres longs a n'en pl... is down (Connection refused"))
        let ascii = beforeLink.unicodeScalars.allSatisfy { $0.isASCII }
        #expect(ascii)
        #expect(beforeLink.hasSuffix("finish). Reply 1 to take it."))
    }
    // A failure too long to fit is left out.
    let long = Texts.fit(name: String(repeating: "a", count: 50), detail: String(repeating: "b", count: 150)) { name, detail in
        "Vigie: \(name) is down" + (detail.map { " (\($0))" } ?? "") + ". Reply 1 to take it."
    }
    #expect(long == "Vigie: \(String(repeating: "a", count: 37))... is down. Reply 1 to take it.")
    #expect(Texts.fit(name: "Léa", detail: "x") { name, detail in "\(name) (\(detail ?? "-"))" } == "Lea (x)")
}

@Test("The rail and the list say whom Vigie paged about an incident nobody has")
func railSaysWhoWasPaged() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let owen = try #require(try await Member.of(paged.acme.owen, in: paged.acme.organization.id, repo: repo))
        let rail = try await NowRail.load(for: owen, repo: repo)
        #expect(rail.tickets.map(\.paged) == ["Rex Alvarez"])
        let list = try await connect(MonitorsLive(), at: "/monitors", as: paged.acme.owen, in: paged.acme.organization.id, repo: repo)
        #expect(await list.html.contains("<b>Paged Rex Alvarez</b>"))
    }
}

@Test("With a rotation, the war room and the On-call tab say escalation alerts every responder and admin")
func escalationCopySaysEveryone() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let incident = try await paged.incident()
        let room = try await connect(
            IncidentLive(), at: "/incidents/\(incident.id)", as: paged.acme.owen, in: paged.acme.organization.id, repo: repo,
            parameters: ["id": incident.id.uuidString]
        )
        #expect(await room.html.contains("Vigie alerts every responder and admin at"))
        #expect(await !room.html.contains("the admins"))
        let tab = try await connect(OrganizationLive(), at: "/organization/on-call", as: paged.acme.owen, in: paged.acme.organization.id, repo: repo)
        #expect(await tab.html.contains("Vigie alerts every responder and admin by mail, and texts whoever confirmed a phone, once."))
        #expect(await tab.html.contains("An incident goes to whoever is on call, by mail and text"))
    }
}

// MARK: - Replying "1"

private let rexPhone = "+33610000000"
private let samPhone = "+33610000001"

extension Paged {
    func answers(to phone: String) async throws -> [String] {
        try await texts().filter { $0.phone == phone }.map(\.body)
    }
}

@Test("Replying 1 takes the incident for whoever was paged; the feed says it came by text")
func replyOneTakes() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        try await OnCallContext.reply(from: rexPhone, body: " 1 ", repo: repo)

        let incident = try await paged.incident()
        #expect(incident.assigneeId == paged.acme.rex.id)
        let taken = try #require(try await paged.feed().last)
        #expect(taken.kind == .takenByText)
        #expect(taken.authorName == "Rex Alvarez")
        #expect(taken.sentence(for: paged.monitor) == "Took the incident by text.")
        let link = try Roost.url("/incidents/\(incident.id)")
        #expect(try await paged.answers(to: rexPhone).contains("Vigie: you have the Payments webhooks incident. \(link)"))
        let incoming = try await repo.query(TextMessage.self).where { $0.direction == TextMessage.Direction.incoming }.all()
        #expect(incoming.map(\.body) == [" 1 "])
    }
}

@Test("A second reply 1, after the escalation texted everyone, says who has it")
func secondReplySaysWhoHasIt() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let incident = try await paged.incident()
        _ = try await Escalation.escalate(
            incident.id, now: incident.startedAt.addingTimeInterval(16 * 60), repo: repo, mailer: TestDelivery(), jobs: nil
        )
        try await OnCallContext.reply(from: rexPhone, body: "1", repo: repo)
        try await OnCallContext.reply(from: samPhone, body: "1", repo: repo)
        #expect(try await paged.incident().assigneeId == paged.acme.rex.id)
        #expect(try await paged.answers(to: samPhone).contains("Vigie: Rex Alvarez has it already."))
    }
}

@Test("Replying 1 to an incident that recovered says it's over, and takes nothing")
func replyWhenOverSaysSo() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        try await paged.record("up")
        try await OnCallContext.reply(from: rexPhone, body: "1", repo: repo)
        #expect(try await paged.incident().assigneeId == nil)
        #expect(try await paged.answers(to: rexPhone).contains("Vigie: that incident is over."))
    }
}

@Test("Any reply but 1 explains, and takes nothing")
func otherReplyExplains() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        try await OnCallContext.reply(from: rexPhone, body: "on it", repo: repo)
        #expect(try await paged.incident().assigneeId == nil)
        #expect(try await paged.answers(to: rexPhone).contains("Vigie: reply 1 to take the incident."))
    }
}

@Test("A number Vigie never paged, or paged over 24 hours ago, gets no answer")
func unknownOrOldGetsNothing() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let before = try await paged.texts().count
        try await OnCallContext.reply(from: "+33699999999", body: "1", repo: repo)
        try await OnCallContext.reply(from: rexPhone, body: "1", now: .now.addingTimeInterval(25 * 3600), repo: repo)
        #expect(try await paged.texts().count == before)
        #expect(try await paged.incident().assigneeId == nil)
        // Both are kept, as any incoming text.
        #expect(try await repo.query(TextMessage.self).where { $0.direction == TextMessage.Direction.incoming }.all().count == 2)
    }
}

@Test("Someone who isn't a responder any more can't take it by text")
func formerResponderGetsNothing() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let organizationId = paged.acme.organization.id, rexId = paged.acme.rex.id
        let membership = try #require(
            try await repo.query(Membership.self).where { $0.organizationId == organizationId && $0.userId == rexId }.first()
        )
        _ = try await repo.update(Membership.self, id: membership.id, Changes<Membership>().setting(\.role, to: .observer))
        try await OnCallContext.reply(from: rexPhone, body: "1", repo: repo)
        #expect(try await paged.incident().assigneeId == nil)
    }
}

@Test("Replying 1 from /dev/texts takes the incident")
func devReplyTakes() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        let (dev, token) = try await AccountsContext(repo: repo).register(email: "dev@vigie.test", password: "a-long-password", organization: "Dev")
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(dev, token: token)
        let page = try await browser.get("/dev/texts")
        _ = try await browser.post("/dev/texts/reply", form: ["phone": rexPhone, "body": "1", "_csrf_token": csrf(page)])
        #expect(try await paged.incident().assigneeId == paged.acme.rex.id)
        #expect(try await browser.get("/dev/texts").text.contains("Vigie: you have the Payments webhooks incident."))
        await app.shutdown()
    }
}

@Test("A reply from a number that changed hands since the page takes nothing")
func replyFromReassignedNumberGetsNothing() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await paged.record("down", failure: "Connection refused")
        // Rex drops his number, and someone else confirms it.
        try await AccountsContext(repo: repo).removePhone(for: paged.acme.rex)
        _ = try await repo.update(
            User.self, id: paged.acme.owen.id,
            Changes<User>().setting(\.phone, to: rexPhone).setting(\.phoneConfirmedAt, to: Date.now)
        )
        let before = try await paged.texts().count
        try await OnCallContext.reply(from: rexPhone, body: "1", repo: repo)
        #expect(try await paged.incident().assigneeId == nil)
        #expect(try await paged.texts().count == before)
    }
}

@Test("A webhook that fails says why without its URL's path, which holds its secret")
func webhookFailureHidesPath() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let job = SendWebhookJob()
        let parameters = SendWebhookJob.Parameters(url: "http://127.0.0.1:9/services/T0/B0/secret", text: "Hello")
        let context = JobContext(repository: repo, queue: InMemoryJobQueue(runInline: false), mailer: TestDelivery())
        let error = await #expect(throws: (any Error).self) { try await job.execute(parameters: parameters, context: context) }
        let text = String(describing: try #require(error))
        #expect(text.hasPrefix("Webhook to 127.0.0.1 failed: "))
        #expect(!text.contains("secret"))
    }
}
