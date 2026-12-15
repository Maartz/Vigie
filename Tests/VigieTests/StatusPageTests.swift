import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme: Ada administers it, Rex responds, Olive observes. Shop just went down; Blog went
/// down too, and nobody tells the outside about it.
private struct Outage {
    let ada: User
    let rex: User
    let olive: User
    let acme: Organization
    let shop: Monitor
    let incident: UUID
    let quiet: UUID
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        acme = try await makeOrganization("Acme", admin: ada, in: repo)
        rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)
        let monitor = try await makeMonitor("Shop", for: ada, in: repo)
        shop = monitor
        incident = try await Self.outage(of: monitor, in: repo)
        quiet = try await Self.outage(of: makeMonitor("Blog", for: ada, in: repo), in: repo)
    }

    private static func outage(of monitor: Monitor, in repo: any Repo) async throws -> UUID {
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        try await uptime.record("up", latency: 30, for: monitor)
        let monitorId = monitor.id
        try await uptime.record("down", for: #require(try await repo.get(Monitor.self, id: monitorId)))
        return try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first()).id
    }

    func room(as user: User, mailer: TestDelivery = TestDelivery()) async throws -> LiveSession<Connected<IncidentLive>> {
        try await connect(
            IncidentLive(), at: "/incidents/\(incident)", as: user, in: acme.id, repo: repo,
            parameters: ["id": incident.uuidString], mailer: mailer
        )
    }

    func context(_ user: User) async throws -> IncidentsContext {
        try await IncidentsContext(member: #require(Member.of(user, in: acme.id, repo: repo)), repo: repo)
    }

    /// The status page as a visitor opens it: nobody logged in.
    func page(mailer: TestDelivery = TestDelivery()) async throws -> LiveSession<Connected<StatusLive>> {
        let url = "/status/\(acme.id)"
        let conn = Connection(request: HTTPRequest(method: .get, scheme: "http", authority: "vigie.test", path: url))
            .assign(RepositoryKey.self, value: repo)
            .assign(MailerKey.self, value: mailer)
        let context = LiveContext(parameters: ["id": acme.id.uuidString], location: LiveLocation(url: url))
        let session = try await LiveSession(view: Connected(page: StatusLive(), conn: conn), context: context)
        _ = try await session.connect()
        return session
    }

    func publish(_ stage: StatusUpdate.Stage, _ message: String, in room: LiveSession<Connected<IncidentLive>>) async throws {
        _ = try await room.handle(LiveEvent(name: "publish", values: ["stage": [stage.rawValue], "message": [message]]))
    }

    func subscription(_ email: String) async throws -> StatusSubscription? {
        let organizationId = acme.id
        return try await repo.query(StatusSubscription.self).where { $0.organizationId == organizationId && $0.email == email }.first()
    }
}

@Test("A responder's public update reaches the status page and the feed; internal notes and silent incidents stay inside")
func publishedUpdatesReachThePage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let room = try await outage.room(as: outage.rex)
        _ = try await room.handle(LiveEvent(name: "note", values: ["body": ["The payment provider again"]]))
        try await outage.publish(.investigating, "Checkout fails for some customers. We're on it.", in: room)

        let page = try await StatusPage.load(outage.acme.id, repo: repo)
        // Blog's incident has no update: the page doesn't list it.
        #expect(page.ongoing.map(\.incident.id) == [outage.incident])
        #expect(page.ongoing.first?.stage == .investigating)
        #expect(page.past.isEmpty)
        let html = try await outage.page().html
        #expect(html.contains("Acme status"))
        #expect(html.contains("Shop incident"))
        #expect(html.contains("Checkout fails for some customers. We&#39;re on it.") || html.contains("Checkout fails for some customers. We're on it."))
        #expect(!html.contains("payment provider"))
        #expect(!html.contains("Blog incident"))

        let feed = try await IncidentLog.entries(of: outage.incident, in: repo)
        let published = try #require(feed.last)
        #expect(published.kind == .published)
        #expect(published.sentence(for: outage.shop) == "Published on the status page: Investigating. Checkout fails for some customers. We're on it.")

        // The next update follows; resolved moves the incident to the past ones.
        try await outage.publish(.resolved, "Checkout works again.", in: room)
        let after = try await StatusPage.load(outage.acme.id, repo: repo)
        #expect(after.ongoing.isEmpty)
        #expect(after.past.map(\.incident.id) == [outage.incident])
        #expect(after.past.first?.updates.map(\.stage) == [.resolved, .investigating])
        let resolved = try await outage.page().html
        #expect(resolved.contains("Past incidents"))
        #expect(resolved.contains("Resolved "))
    }
}

@Test("Only responders publish, with a message of 1,000 characters at most, while the incident is open")
func publishingRules() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let olive = try await outage.context(outage.olive)
        await #expect(throws: NexusHTTPError.self) {
            try await olive.publish(outage.incident, stage: .investigating, message: "Looking")
        }
        let rex = try await outage.context(outage.rex)
        let blank = await #expect(throws: ValidationErrors.self) {
            try await rex.publish(outage.incident, stage: .investigating, message: "  ")
        }
        #expect(messages(blank) == ["Write the update first"])
        let long = await #expect(throws: ValidationErrors.self) {
            try await rex.publish(outage.incident, stage: .investigating, message: String(repeating: "a", count: 1001))
        }
        #expect(messages(long) == ["Keep the update under 1,000 characters"])

        try await rex.close(outage.incident, cause: "Provider outage")
        let closed = await #expect(throws: ValidationErrors.self) {
            try await rex.publish(outage.incident, stage: .resolved, message: "Fixed")
        }
        #expect(messages(closed) == ["This incident is closed"])
        let incidentId = outage.incident
        #expect(try await repo.query(StatusUpdate.self).where { $0.incidentId == incidentId }.all().isEmpty)

        // The observer reads the room, without its forms.
        let html = try await outage.room(as: outage.olive).html
        #expect(!html.contains("Public update"))
    }
}

@Test("The war room keeps the internal note and the public update apart, and offers the likely stage")
func warRoomOffersBothForms() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let html = try await outage.room(as: outage.rex).html
        #expect(html.contains("Internal note"))
        #expect(html.contains("Your organization only"))
        #expect(html.contains("Public update"))
        #expect(html.contains("Anyone can read it on your status page, and nobody subscribed to it yet."))
        #expect(html.contains(#"value="investigating" checked"#))

        let room = try await outage.room(as: outage.rex)
        try await outage.publish(.identified, "The payment provider is down.", in: room)
        #expect(await room.html.contains(#"value="identified" checked"#))

        // Shop answers again: resolved is likely next.
        try await UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
            .record("up", latency: 30, for: #require(try await repo.get(Monitor.self, id: outage.shop.id)))
        let recovered = try await outage.room(as: outage.rex).html
        #expect(recovered.contains(#"value="resolved" checked"#))
    }
}

@Test("A visitor subscribes from the page, confirms by email, gets each update, and unsubscribes")
func subscribersGetUpdates() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let visitor = TestDelivery()
        let page = try await outage.page(mailer: visitor)
        _ = try await page.handle(LiveEvent(name: "subscribe", values: ["email": ["  Lea@Example.com "]]))
        #expect(await page.html.contains("Check your inbox"))
        let confirmation = try #require(await visitor.sentEmails.first)
        #expect(confirmation.to == "lea@example.com")
        #expect(confirmation.subject == "Confirm your subscription to Acme's status")
        let subscription = try #require(try await outage.subscription("lea@example.com"))
        #expect(!subscription.isConfirmed)
        #expect(confirmation.body.contains("/subscriptions/\(subscription.token)"))

        // Not confirmed: the first update goes to nobody.
        let staff = TestDelivery()
        let room = try await outage.room(as: outage.rex, mailer: staff)
        try await outage.publish(.investigating, "Checkout fails.", in: room)
        #expect(await staff.sentEmails.isEmpty)

        try await StatusPage.confirm(token: subscription.token, repo: repo)
        #expect(try await outage.room(as: outage.rex).html.contains("1 subscriber gets it by email"))
        try await outage.publish(.monitoring, "A fix is out. We're watching.", in: room)
        let update = try #require(await staff.sentEmails.last)
        #expect(update.to == "lea@example.com")
        #expect(update.subject == "[Acme] Monitoring: Shop")
        #expect(update.body.hasPrefix("A fix is out. We're watching."))
        #expect(update.body.contains("/status/\(outage.acme.id)"))
        #expect(update.body.contains("/subscriptions/\(subscription.token)"))

        try await StatusPage.unsubscribe(token: subscription.token, repo: repo)
        #expect(try await outage.subscription("lea@example.com") == nil)
        try await outage.publish(.resolved, "Fixed.", in: room)
        #expect(await staff.sentEmails.count == 1)
    }
}

@Test("Subscribing answers the same whatever the email's state, and sends the link again at most every 10 minutes")
func subscribingTellsNothing() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let page = try await outage.page()
        _ = try await page.handle(LiveEvent(name: "subscribe", values: ["email": ["not an email"]]))
        #expect(await page.html.contains("Enter a valid email address"))
        #expect(try await repo.query(StatusSubscription.self).all().isEmpty)

        let mailer = TestDelivery()
        let now = Date.now
        try await StatusPage.subscribe("lea@example.com", to: outage.acme.id, now: now, repo: repo, mailer: mailer)
        try await StatusPage.subscribe("LEA@example.com", to: outage.acme.id, now: now.addingTimeInterval(60), repo: repo, mailer: mailer)
        #expect(await mailer.sentEmails.count == 1)
        try await StatusPage.subscribe("lea@example.com", to: outage.acme.id, now: now.addingTimeInterval(11 * 60), repo: repo, mailer: mailer)
        #expect(await mailer.sentEmails.count == 2)
        let tokens = Set(await mailer.sentEmails.compactMap { $0.body.firstMatch(of: #/subscriptions/(\S+)/#).map { String($0.1) } })
        #expect(tokens.count == 1)

        let subscription = try #require(try await outage.subscription("lea@example.com"))
        try await StatusPage.confirm(token: subscription.token, repo: repo)
        try await StatusPage.subscribe("lea@example.com", to: outage.acme.id, now: now.addingTimeInterval(30 * 60), repo: repo, mailer: mailer)
        #expect(await mailer.sentEmails.count == 2)
        #expect(try await repo.query(StatusSubscription.self).all().count == 1)

        await #expect(throws: NexusHTTPError.self) {
            try await StatusPage.subscribe("lea@example.com", to: UUID(), repo: repo, mailer: mailer)
        }
    }
}

@Test("The email's link opens a page whose buttons confirm or unsubscribe; opening it changes nothing")
func subscriptionLinks() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        try await StatusPage.subscribe("lea@example.com", to: outage.acme.id, repo: repo, mailer: TestDelivery())
        let token = try #require(try await outage.subscription("lea@example.com")).token
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()

        let pending = try await browser.get("/subscriptions/\(token)")
        #expect(pending.status.code == 200)
        #expect(pending.text.contains("Confirm my subscription"))
        #expect(try await outage.subscription("lea@example.com")?.isConfirmed == false)

        let confirmed = try await browser.post("/subscriptions/\(token)", form: ["_csrf_token": csrf(pending)])
        #expect(confirmed.status.code == 303 || confirmed.status.code == 302)
        #expect(try await outage.subscription("lea@example.com")?.isConfirmed == true)
        let manage = try await browser.get("/subscriptions/\(token)")
        #expect(manage.text.contains("Unsubscribe"))

        let left = try await browser.post("/subscriptions/\(token)", form: ["_csrf_token": csrf(manage), "_method": "DELETE"])
        #expect(left.text.contains("No more emails from Acme"))
        #expect(try await outage.subscription("lea@example.com") == nil)

        let gone = try await browser.get("/subscriptions/\(token)")
        #expect(gone.status.code == 404)
        #expect(gone.text.contains("This link no longer works"))
    }
}

@Test("The status page shows only the monitors the team shows, by the name customers read")
func statusPageChoosesItsMonitors() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let ada = try await monitors(of: outage.ada, in: repo)
        // Shop goes by its public name; Blog stays internal. The edit form keeps both.
        let shop = try FormValues(["name": "Shop", "kind": "http", "url": "http://127.0.0.1:9", "onStatusPage": "true", "publicName": "Online store"])
            .decode(Monitor.editable)
        _ = try await ada.update(outage.shop.id, with: shop)
        let blogId = try #require(try await repo.query(Monitor.self).where { $0.name == "Blog" }.first()).id
        let blog = try FormValues(["name": "Blog", "kind": "http", "url": "http://127.0.0.1:9", "onStatusPage": "false", "publicName": ""])
            .decode(Monitor.editable)
        _ = try await ada.update(blogId, with: blog)
        let long = try FormValues(["name": "Blog", "kind": "http", "url": "http://127.0.0.1:9", "publicName": String(repeating: "a", count: 81)])
            .decode(Monitor.editable)
        await #expect(throws: ValidationErrors.self) { _ = try await ada.update(blogId, with: long) }

        let page = try await outage.page().html
        #expect(page.contains("Online store"))
        #expect(!page.contains("Blog"))
        #expect(!page.contains(">Shop<"))

        // Blog's room has nothing to publish; the context refuses it too.
        let blogIncident = outage.quiet
        let room = try await connect(IncidentLive(), at: "/incidents/\(blogIncident)", as: outage.rex, in: outage.acme.id, repo: repo, parameters: ["id": blogIncident.uuidString])
        let html = await room.html
        #expect(html.contains("Not shown there"))
        #expect(!html.contains(#"esw-submit="publish""#))
        let refused = await #expect(throws: ValidationErrors.self) {
            try await outage.context(outage.rex).publish(blogIncident, stage: .investigating, message: "Looking")
        }
        #expect(messages(refused) == ["This monitor isn't on the status page: there's nothing to publish"])

        // A subscriber's email names the monitor as the page does.
        try await StatusPage.subscribe("fan@example.com", to: outage.acme.id, repo: repo, mailer: TestDelivery())
        let token = try #require(try await repo.query(StatusSubscription.self).first()).token
        _ = try await StatusPage.confirm(token: token, repo: repo)
        let update = try await outage.context(outage.rex).publish(outage.incident, stage: .investigating, message: "Looking into it")
        let mailer = TestDelivery()
        try await StatusPage.notify(update, repo: repo, mailer: mailer, jobs: nil)
        #expect(await mailer.sentEmails.first?.subject == "[Acme] Investigating: Online store")

        // The edit form reads the choices it saved.
        let saved = try #require(try await repo.get(Monitor.self, id: blogId))
        #expect(FormValues(saved, Monitor.editable)[\Monitor.onStatusPage].value == "false")
        #expect(FormValues(outage.shop, Monitor.editable)[\Monitor.onStatusPage].value == "")
    }
}
