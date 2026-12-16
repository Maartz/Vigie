import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme: Ada administers it, Rex and Sam respond, Olive observes. Shop just went down.
private struct Room {
    let ada: User
    let rex: User
    let sam: User
    let olive: User
    let acme: Organization
    let shop: Monitor
    let incident: UUID
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        acme = try await makeOrganization("Acme", admin: ada, in: repo)
        rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        sam = try await makeUser("sam@vigie.test", in: repo)
        try await addMember(sam, to: acme, role: .responder, in: repo)
        olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)
        // Locals: #require's closures can't capture self before init ends.
        let monitor = try await makeMonitor("Shop", for: ada, in: repo)
        let monitorId = monitor.id
        shop = monitor
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        try await uptime.record("up", latency: 30, for: monitor)
        let up = try #require(try await repo.get(Monitor.self, id: monitorId))
        try await uptime.record("down", for: up)
        let opened = try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first())
        incident = opened.id
    }

    var path: String {
        "/incidents/\(incident)"
    }

    func open(_ url: String? = nil, as user: User, mailer: any MailDelivery = TestDelivery()) async throws -> LiveSession<Connected<IncidentLive>> {
        try await connect(IncidentLive(), at: url ?? path, as: user, in: acme.id, repo: repo, parameters: ["id": incident.uuidString], mailer: mailer)
    }

    func context(_ user: User) async throws -> IncidentsContext {
        try await IncidentsContext(member: #require(Member.of(user, in: acme.id, repo: repo)), repo: repo)
    }

    func entries() async throws -> [IncidentEntry] {
        try await IncidentLog.entries(of: incident, in: repo)
    }

    func recover() async throws {
        try await UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
            .record("up", latency: 30, for: #require(try await repo.get(Monitor.self, id: shop.id)))
    }
}

@Test("A responder takes the incident and writes notes, each signed with their role")
func responderTakesAndNotes() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        let page = try await room.open(as: room.rex)
        #expect(await page.html.contains("<h1>Shop</h1>"))
        #expect(await page.html.contains(#"<dd class="who-big nobody">Nobody yet</dd>"#))
        #expect(await page.html.contains("Shop stopped answering."))

        _ = try await page.handle(LiveEvent(name: "take"))
        #expect(await page.html.contains(/class="who-big"><span class="av" aria-hidden="true">[A-Z?]+<\/span><span><span class="addr" title="You">You</))
        #expect(await page.html.contains("Took the incident."))
        #expect(await !page.html.contains(#"esw-click="take""#))

        _ = try await page.handle(LiveEvent(name: "note", values: ["body": ["  "]]))
        #expect(await page.html.contains("Write something first"))
        let long = String(repeating: "a", count: 2001)
        _ = try await page.handle(LiveEvent(name: "note", values: ["body": [long]]))
        #expect(await page.html.contains("Keep the note under 2,000 characters"))
        _ = try await page.handle(LiveEvent(name: "note", values: ["body": ["Restarting the pods"]]))
        #expect(await page.html.contains(#"<p class="bubble">Restarting the pods</p>"#))
        #expect(await !page.html.contains("Restarting the pods</textarea>"))

        let mine = try await room.entries().filter { !$0.byVigie }
        #expect(mine.map(\.kind) == [.taken, .note])
        #expect(mine.allSatisfy { $0.authorEmail == "rex@vigie.test" && $0.authorRole == .responder && !$0.authorExternal })
        #expect(try await repo.get(Incident.self, id: room.incident)?.assigneeId == room.rex.id)
    }
}

@Test("Taking an incident someone else has says from whom")
func takingOverSaysFromWhom() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        try await room.context(room.rex).take(room.incident)
        let error = await #expect(throws: ValidationErrors.self) { try await room.context(room.rex).take(room.incident) }
        #expect(messages(error) == ["It's already yours"])

        let page = try await room.open(as: room.sam)
        #expect(await page.html.contains(/class="who-big email"><span class="av" aria-hidden="true">R<\/span><span><span class="addr" title="rex@vigie.test">rex@vigie.test</))
        #expect(await page.html.contains("Take over from rex@vigie.test"))
        _ = try await page.handle(LiveEvent(name: "take"))
        #expect(await page.html.contains("Took the incident over from rex@vigie.test."))
        #expect(try await room.entries().last?.body == "rex@vigie.test")
        #expect(try await repo.get(Incident.self, id: room.incident)?.assigneeId == room.sam.id)
    }
}

@Test("Closing an incident that hasn't recovered asks to confirm, needs a cause, and says so in the feed")
func closingWithoutRecovery() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        let page = try await room.open("\(room.path)?close", as: room.rex)
        #expect(await page.html.contains("Close without recovery?"))
        #expect(await page.html.contains("Shop is still down."))
        let blank = try await page.handle(LiveEvent(name: "close", values: ["cause": [""]]))
        #expect(blank.navigation == nil)
        #expect(await page.html.contains("Give the cause"))

        let closed = try await page.handle(LiveEvent(name: "close", values: ["cause": ["The shop shut down for good"]]))
        #expect(closed.navigation == LiveNavigation(kind: .patch, url: room.path))
        let incident = try #require(try await repo.get(Incident.self, id: room.incident))
        #expect(incident.isClosed && !incident.isRecovered)
        #expect(incident.closedBy == room.rex.id)
        #expect(incident.cause == "The shop shut down for good")
        #expect(try await room.entries().last?.kind == .closedUnrecovered)
        let html = await page.html
        #expect(html.contains("by rex@vigie.test.</strong> Cause: The shop shut down for good"))
        #expect(html.contains("Closed the incident without recovery. Cause: The shop shut down for good"))
        #expect(!html.contains("Post note"))
        #expect(!html.contains(#"id="incident-modal""#))
    }
}

@Test("A recovered incident closes with its cause, and the room turns read-only")
func closedRoomIsReadOnly() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        try await room.recover()
        let page = try await room.open("\(room.path)?close", as: room.rex)
        #expect(await page.html.contains("Close the incident"))
        _ = try await page.handle(LiveEvent(name: "close", values: ["cause": ["A bad deploy, rolled back"]]))
        #expect(try await room.entries().last?.kind == .closed)

        let rex = try await room.context(room.rex)
        for attempt in [
            { try await rex.take(room.incident) },
            { try await rex.note(room.incident, "One more thing") },
            { try await rex.close(room.incident, cause: "Again") },
        ] as [@Sendable () async throws -> Void] {
            let error = await #expect(throws: ValidationErrors.self) { try await attempt() }
            #expect(messages(error) == ["This incident is closed"])
        }
        // ?close opens nothing anymore.
        let again = try await room.open("\(room.path)?close", as: room.rex)
        #expect(await !again.html.contains(#"id="incident-modal""#))
    }
}

@Test("Observers read the room without acting in it")
func observersOnlyRead() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        let page = try await room.open("\(room.path)?close", as: room.olive)
        let html = await page.html
        #expect(html.contains("Shop stopped answering."))
        #expect(html.contains("Observers follow the war room; admins and responders act in it."))
        #expect(!html.contains(#"esw-click="take""#))
        #expect(!html.contains("Post note"))
        #expect(!html.contains(#"id="incident-modal""#))
        #expect(try await (room.open("\(room.path)?handover", as: room.olive)).html.contains(#"id="handover-modal""#) == false)
        for attempt in [
            { try await room.context(room.olive).take(room.incident) },
            { try await room.context(room.olive).handOver(room.incident, to: room.rex.id, note: "") },
        ] as [@Sendable () async throws -> Void] {
            let error = await #expect(throws: NexusHTTPError.self) { try await attempt() }
            #expect(error?.status == .forbidden)
        }
    }
}

@Test("The escalation alerts the admins, so an admin takes the incident like a responder")
func adminsAct() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        let page = try await room.open(as: room.ada)
        #expect(await page.html.contains(#"esw-click="take""#))
        _ = try await page.handle(LiveEvent(name: "take"))
        #expect(await page.html.contains("Took the incident."))
        #expect(try await room.entries().last?.authorRole == .admin)
    }
}

@Test("A member who acts hands the incident to another, who gets an email; the timeline keeps their note")
func handOver() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        try await room.context(room.rex).take(room.incident)
        #expect(try await room.open(as: room.rex).html.contains(#"href="/incidents/\#(room.incident)?handover""#))

        let mailer = TestDelivery()
        let page = try await room.open("\(room.path)?handover", as: room.rex, mailer: mailer)
        let modal = await page.html
        #expect(modal.contains(#"id="handover-modal""#))
        // The others who act: not Rex, who has it, nor Olive, who observes.
        #expect(modal.contains(#"<option value="\#(room.ada.id.uuidString)">ada@vigie.test, admin</option>"#))
        #expect(modal.contains("sam@vigie.test, responder"))
        #expect(!modal.contains("rex@vigie.test, responder"))
        #expect(!modal.contains("olive@vigie.test"))

        #expect(modal.contains(#"<option value="" selected>Choose a teammate</option>"#))
        _ = try await page.handle(LiveEvent(name: "handover", values: ["to": [""], "note": ["Over to you."]]))
        #expect(await page.html.contains("Choose who gets it"))
        _ = try await page.handle(LiveEvent(name: "handover", values: ["to": [room.sam.id.uuidString], "note": [String(repeating: "a", count: 2001)]]))
        #expect(await page.html.contains("Keep the note under 2,000 characters"))
        _ = try await page.handle(LiveEvent(name: "handover", values: ["to": [room.sam.id.uuidString], "note": ["The load balancer is the suspect."]]))
        let after = try await room.open(as: room.rex).html
        #expect(after.contains("Handed the incident to sam@vigie.test."))
        #expect(after.contains("The load balancer is the suspect."))
        let incident = try #require(try await repo.get(Incident.self, id: room.incident))
        #expect(incident.assigneeId == room.sam.id)

        // The email waits in the outbox until the change commits, then goes out.
        let mail = try #require(await mailer.sentEmails.last)
        #expect(mail.to == "sam@vigie.test")
        #expect(mail.subject == "rex@vigie.test handed you the Shop incident")
        #expect(mail.body.contains("The load balancer is the suspect."))
        #expect(mail.body.contains("/incidents/\(room.incident)"))
        #expect(try await room.entries().last?.body == "Mail delivered to sam@vigie.test")

        // Refused: to whoever has it, to oneself, to an observer, once closed.
        let sam = try await room.context(room.sam)
        for (to, message) in [(room.sam.id, "Take the incident instead"), (room.olive.id, "Choose an admin or a responder of the organization")] {
            let error = await #expect(throws: ValidationErrors.self) { try await sam.handOver(room.incident, to: to, note: "") }
            #expect(messages(error) == [message])
        }
        let ada = try await room.context(room.ada)
        let theirs = await #expect(throws: ValidationErrors.self) { try await ada.handOver(room.incident, to: room.sam.id, note: "") }
        #expect(messages(theirs) == ["It's already theirs"])
        try await sam.close(room.incident, cause: "A bad deploy.")
        let closed = await #expect(throws: ValidationErrors.self) { try await sam.handOver(room.incident, to: room.rex.id, note: "") }
        #expect(messages(closed) == ["This incident is closed"])
    }
}

@Test("The room opens for members of the incident's organization, whichever they work in; others get a 404")
func strangersGetNotFound() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        let accounts = AccountsContext(repo: repo)
        let (eve, eveToken) = try await accounts.register(email: "eve@vigie.test", password: "a-long-password", organization: "Initech")
        // Ivy responds for Acme, but works in her own organization.
        let (ivy, ivyToken) = try await accounts.register(email: "ivy@vigie.test", password: "a-long-password", organization: "Ivy Co")
        try await addMember(ivy, to: room.acme, role: .responder, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)

        let ivys = app.browser()
        await ivys.signIn(ivy, token: ivyToken)
        let page = try await ivys.get(room.path)
        #expect(page.status == .ok)
        #expect(page.text.contains("<h1>Shop</h1>"))

        let eves = app.browser()
        await eves.signIn(eve, token: eveToken)
        #expect(try await eves.get(room.path).status == .notFound)
        #expect(try await eves.get("/incidents/\(UUID())").status == .notFound)

        // The monitor's page links each incident's room.
        #expect(try await ivys.get("/monitors/\(room.shop.id)").text.contains(#"href="\#(room.path)""#))
        await app.shutdown()
    }
}

@Test("An open room follows the feed, and closes for a reader who loses access")
func roomFollowsTheFeed() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        let live = IncidentLive()
        let conn = request(room.path, as: room.olive, in: room.acme.id, repo: repo)
        let context = LiveContext(parameters: ["id": room.incident.uuidString], location: LiveLocation(url: room.path))
        let state = try await live.mount(conn, context: context)

        try await room.context(room.sam).note(room.incident, "Looking at the load balancer")
        let followed = try await live.handleInfo(.changed, state: state, conn: conn)
        #expect(live.render(followed).html.contains("Looking at the load balancer"))

        let olives = try #require(try await Member.of(room.olive, in: room.acme.id, repo: repo)).membership.id
        let admin = try await OrganizationsContext(member: #require(Member.of(room.ada, in: room.acme.id, repo: repo)), repo: repo)
        try await admin.deactivate(olives, reason: "Audit done")
        let closed = try await live.handleInfo(.changed, state: followed, conn: conn)
        #expect(live.render(closed).html.contains("Access removed"))
    }
}

@Test("The feed folds a run of alert deliveries into one entry, and leaves the others alone")
func feedFoldsDeliveries() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        for email in ["a@vigie.test", "b@vigie.test", "c@vigie.test"] {
            try await IncidentLog.write(.alertDelivered, body: "Mail delivered to \(email)", incident: room.incident, in: repo)
        }
        // With the alerts of the incident's opening, delivered the same way.
        let run = try await room.entries().filter { $0.kind == .alertDelivered }.count
        try await room.context(room.rex).take(room.incident)
        try await IncidentLog.write(.alertDelivered, body: "Mail delivered to d@vigie.test", incident: room.incident, in: repo)

        let page = try await room.open(as: room.rex)
        let html = await page.html
        #expect(run >= 3)
        #expect(html.contains("</svg>\(run) alerts delivered</summary>"))
        #expect(html.contains("</svg>Mail delivered to c@vigie.test</li>"))
        // Alone after the take, the last delivery keeps its own line.
        #expect(html.contains(#"<p class="tl-text">Mail delivered to d@vigie.test</p>"#))
        #expect(html.contains(#"<span class="tag">Internal</span>"#) == false)
    }
}

@Test("The monitor's page points to the war room while its incident is open, says who has it, and takes it")
func monitorPagePointsToTheRoom() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        func session(as user: User) async throws -> LiveSession<Connected<MonitorLive>> {
            try await connect(
                MonitorLive(), at: "/monitors/\(room.shop.id)", as: user, in: room.acme.id, repo: repo,
                parameters: ["id": room.shop.id.uuidString]
            )
        }
        func page(as user: User) async throws -> String {
            try await session(as: user).html
        }
        let down = try await page(as: room.rex)
        #expect(down.contains(#"class="alert incident-alert down""#))
        #expect(down.contains("Nobody has taken it yet."))
        #expect(down.contains(#"esw-click="take">Take it</button>"#))
        #expect(down.contains(#"<a class="btn" href="\#(room.path)">Open the war room</a>"#))
        // An observer follows it: no Take.
        #expect(try await !page(as: room.olive).contains("Take it"))
        // The list's peek points to the room too.
        let peek = try await connect(MonitorsLive(), at: "/monitors?peek=\(room.shop.id)", as: room.olive, in: room.acme.id, repo: repo)
        #expect(await peek.html.contains(#"<a class="btn primary" href="\#(room.path)">Open the war room</a>"#))

        let rex = try await session(as: room.rex)
        _ = try await rex.handle(LiveEvent(name: "take"))
        let taken = await rex.html
        #expect(taken.contains("You have it."))
        #expect(!taken.contains("Take it"))
        #expect(try await repo.get(Incident.self, id: room.incident)?.assigneeId == room.rex.id)
        #expect(try await page(as: room.sam).contains("rex@vigie.test has it."))
        #expect(try await page(as: room.sam).contains(#"<a class="btn primary" href="\#(room.path)">Open the war room</a>"#))

        try await UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
            .record("up", latency: 30, for: #require(try await repo.get(Monitor.self, id: room.shop.id)))
        let recovered = try await page(as: room.rex)
        #expect(recovered.contains("not closed.</strong> Give it a cause in the war room to close it."))

        try await room.context(room.rex).close(room.incident, cause: "A bad deploy.")
        #expect(try await !page(as: room.rex).contains("incident-alert"))
    }
}

@Test("While nothing is published, the console says customers see the monitor down without a word")
func consoleSaysWhatCustomersSee() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let room = try await Room(repo)
        #expect(try await room.open(as: room.rex).html.contains("Customers see it down, with no explanation"))
        try await room.context(room.rex).close(room.incident, cause: "A bad deploy.")
        let closed = try await room.open(as: room.rex).html
        #expect(closed.contains("Nothing was posted publicly"))
        #expect(closed.contains(/Closed at \d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC by rex@vigie.test./))
    }
}
