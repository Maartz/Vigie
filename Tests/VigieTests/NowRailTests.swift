import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme: Ada administers it, Rex and Sam respond. Shop, then API, then Blog go down; Rex
/// takes Blog's incident. Docs stays up.
private struct Outage {
    let ada: User
    let rex: User
    let sam: User
    let acme: Organization
    let shop: Monitor
    let api: Monitor
    let blog: Monitor
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        acme = try await makeOrganization("Acme", admin: ada, in: repo)
        rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        sam = try await makeUser("sam@vigie.test", in: repo)
        try await addMember(sam, to: acme, role: .responder, in: repo)
        shop = try await makeMonitor("Shop", for: ada, in: repo)
        api = try await makeMonitor("API", for: ada, in: repo)
        blog = try await makeMonitor("Blog", for: ada, in: repo)
        _ = try await makeMonitor("Docs", for: ada, in: repo)
        for monitor in [shop, api, blog] {
            try await record("down", for: monitor)
        }
        try await context(rex).take(incident(of: blog).id)
    }

    func record(_ status: String, for monitor: Monitor) async throws {
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        try await uptime.record(status, latency: status == "up" ? 30 : nil, for: #require(try await repo.get(Monitor.self, id: monitor.id)))
    }

    func incident(of monitor: Monitor) async throws -> Incident {
        let id = monitor.id
        return try #require(try await repo.query(Incident.self).where { $0.monitorId == id }.orderBy(\.startedAt, .desc).first())
    }

    func member(_ user: User) async throws -> Member {
        try #require(try await Member.of(user, in: acme.id, repo: repo))
    }

    func context(_ user: User) async throws -> IncidentsContext {
        try await IncidentsContext(member: member(user), repo: repo)
    }

    func rail(_ user: User) async throws -> NowRail {
        try await NowRail.load(for: member(user), repo: repo)
    }
}

@Test("The rail lists the incidents still down: nobody's first, the nearest escalation first, then the others")
func railOrder() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let shop = try await outage.incident(of: outage.shop)

        let rail = try await outage.rail(outage.ada)
        #expect(rail.tickets.map(\.monitor.name) == ["Shop", "API", "Blog"])
        #expect(rail.unowned == 2)
        #expect(rail.monitors == 4)
        #expect(rail.tickets[0].escalatesAt == shop.startedAt.addingTimeInterval(15 * 60))
        #expect(rail.tickets[2].assignee?.email == "rex@vigie.test")
        #expect(rail.tickets[2].escalatesAt == nil)

        // Recovered, Shop leaves the rail; without escalation, nothing burns.
        try await outage.record("up", for: outage.shop)
        try await OrganizationsContext(repo: repo).setEscalation(outage.acme.id, to: nil, by: outage.member(outage.ada), jobs: nil)
        let after = try await outage.rail(outage.ada)
        #expect(after.tickets.map(\.monitor.name) == ["API", "Blog"])
        #expect(after.tickets.allSatisfy { $0.escalatesAt == nil })
    }
}

@Test("Only the rail of those who act offers Take, on the incidents nobody has; their own says You")
func railTake() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let shop = try await outage.incident(of: outage.shop)
        let tag = #"<input type="hidden" name="_csrf_token" value="t">"#

        let rex = NowRailView(rail: try await outage.rail(outage.rex), csrfTag: tag).render()
        #expect(rex.contains(#"action="/incidents/\#(shop.id)/take""#))
        #expect(rex.contains(tag))
        #expect(rex.contains("3 down"))
        #expect(rex.contains("2 not taken yet"))
        #expect(rex.contains("<span>You</span>"))

        // The escalation alerts the admins: their rail offers Take too.
        let ada = NowRailView(rail: try await outage.rail(outage.ada), csrfTag: tag).render()
        #expect(ada.contains(#"action="/incidents/\#(shop.id)/take""#))
        #expect(ada.contains("<span>rex</span>"))

        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: outage.acme, role: .observer, in: repo)
        let observer = NowRailView(rail: try await outage.rail(olive), csrfTag: tag).render()
        #expect(!observer.contains("/take"))
        #expect(observer.contains("Nobody yet"))
        // The stream sends it on one line: an event's data can't hold a line break.
        #expect(!RailController.render(try await outage.rail(outage.rex), csrfTag: tag).contains("\n"))
    }
}

@Test("A calm rail counts what's watched; a long one shows three tickets and how many more")
func railFaces() {
    let calm = NowRailView(rail: NowRail(monitors: 12, maintenance: 2), csrfTag: "").render()
    #expect(calm.contains("All up"))
    #expect(calm.contains("12 monitors, 2 in maintenance"))
    // Down, but its responder closed the incident without recovery.
    let quiet = NowRailView(rail: NowRail(monitors: 12, down: 1), csrfTag: "").render()
    #expect(quiet.contains(#"<span class="g down" aria-hidden="true"></span><span class="n">1 down</span>"#))
    #expect(quiet.contains("No incident open: closed without recovery"))
    #expect(!quiet.contains("All up"))

    let tickets = (1 ... 5).map { index in
        var monitor = Monitor()
        monitor.name = "Site \(index)"
        var incident = Incident()
        incident.id = UUID()
        incident.startedAt = .now.addingTimeInterval(-60)
        return NowRail.Ticket(incident: incident, monitor: monitor, assignee: nil, escalatesAt: nil, escalated: index == 1)
    }
    let long = NowRailView(rail: NowRail(tickets: tickets, monitors: 5), csrfTag: "").render()
    #expect(long.contains("Site 3"))
    #expect(!long.contains(">Site 4<"))
    #expect(long.contains("2 more down"))
    #expect(long.contains("Site 4, Site 5"))
    #expect(long.contains("Admins alerted"))
}

@Test("Take from the rail opens the war room; a second responder doesn't take it from the first")
func railTakeRace() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let accounts = AccountsContext(repo: repo)
        let (rex, rexToken) = try await accounts.register(email: "rex@vigie.test", password: "a-long-password", organization: "Rex's own")
        let (sam, samToken) = try await accounts.register(email: "sam@vigie.test", password: "a-long-password", organization: "Sam's own")
        try await addMember(rex, to: acme, role: .responder, in: repo)
        try await addMember(sam, to: acme, role: .responder, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        try await uptime.record("down", for: shop)
        let shopId = shop.id
        let incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == shopId }.first())

        let app = try await TestApp(Vigie.self, repository: repo)
        func inAcme(_ user: User, token: String) async throws -> TestBrowser<Vigie> {
            let browser = app.browser()
            await browser.signIn(user, token: token)
            _ = try await browser.post("/organizations/\(acme.id)/current", form: ["_csrf_token": csrf(browser.get("/monitors"))])
            return browser
        }
        let rexBrowser = try await inAcme(rex, token: rexToken)
        let samBrowser = try await inAcme(sam, token: samToken)

        let samPage = try await samBrowser.get("/monitors")
        let rexPage = try await rexBrowser.get("/monitors")
        #expect(rexPage.text.contains(#"id="now-rail""#))
        #expect(rexPage.text.contains(#"action="/incidents/\#(incident.id)/take""#))

        let taken = try await rexBrowser.post("/incidents/\(incident.id)/take", form: ["_csrf_token": csrf(rexPage)])
        #expect(taken.header("Location") == "/incidents/\(incident.id)")
        #expect(try await repo.get(Incident.self, id: incident.id)?.assigneeId == rex.id)

        // Sam's rail still offered Take: the room says who was first, and Rex keeps it.
        let late = try await samBrowser.post("/incidents/\(incident.id)/take", form: ["_csrf_token": csrf(samPage)])
        #expect(late.header("Location") == "/incidents/\(incident.id)")
        #expect(try await repo.get(Incident.self, id: incident.id)?.assigneeId == rex.id)
        #expect(try await samBrowser.get("/incidents/\(incident.id)").text.contains("rex@vigie.test took it first"))

        // The public status page has no rail.
        #expect(try await samBrowser.get("/status/\(acme.id)").text.contains("now-rail") == false)
    }
}

private actor Tally {
    var count = 0

    func add() {
        count += 1
    }
}

@Test("A change of status, a take or an escalation tells the organization's rails; a check that changes nothing doesn't")
func railChanges() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let tally = Tally()
        let token = vigiePubSub.subscribe(NowRail.topic(outage.acme.id)) { _ in await tally.add() }
        defer { vigiePubSub.unsubscribe(token) }
        // The monitors list, which says who has each incident too. A live page's events all
        // travel on Roost's one topic, "roost.live", with theirs in the payload (FRICTIONS #80).
        let lists = Tally()
        let listTopic = MonitorEvent.topic(outage.acme.id)
        let listToken = vigiePubSub.subscribe("roost.live") { message in
            if message.payload["topic"] as? String == listTopic { await lists.add() }
        }
        defer { vigiePubSub.unsubscribe(listToken) }

        try await outage.record("down", for: outage.shop)
        #expect(await tally.count == 0)
        try await outage.record("up", for: outage.shop)
        #expect(await tally.count == 1)
        try await outage.context(outage.sam).take(outage.incident(of: outage.api).id)
        #expect(await tally.count == 2)

        // Shop down again, past its 15 minutes: its ticket says the admins know.
        try await outage.record("down", for: outage.shop)
        let reopened = try await outage.incident(of: outage.shop)
        #expect(await tally.count == 3)
        let later = reopened.startedAt.addingTimeInterval(16 * 60)
        let listed = await lists.count
        #expect(try await Escalation.escalate(reopened.id, now: later, repo: repo, mailer: TestDelivery(), jobs: nil) == .escalated)
        #expect(await tally.count == 4)
        let relisted = await lists.count
        #expect(relisted == listed + 1)
        #expect(try await outage.rail(outage.ada).tickets.first { $0.incident.id == reopened.id }?.escalated == true)
    }
}

@Test("The list shows the down monitors as the rail orders them, and who has each")
func listSaysWhoHasIt() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let outage = try await Outage(repo)
        let names = { (html: String) in html.matches(of: /class="mon-name"[^>]*>([^<]+)</).map { String($0.1) } }

        let list = try await connect(MonitorsLive(), at: "/monitors", as: outage.rex, in: outage.acme.id, repo: repo)
        var html = await list.html
        #expect(names(html) == ["Shop", "API", "Blog", "Docs"])
        #expect(html.matches(of: /2 not taken yet/).count == 2)
        #expect(html.matches(of: /<b>Nobody yet<\/b>/).count == 2)
        #expect(html.matches(of: /Alerts the admins at <time/).count == 2)
        #expect(html.contains("<b>You</b>"))
        #expect(html.contains("Took it at <time"))

        // Sam takes Shop: Ada's list says so, and Shop goes after API, which nobody has.
        try await outage.context(outage.sam).take(outage.incident(of: outage.shop).id)
        let ada = try await connect(MonitorsLive(), at: "/monitors", as: outage.ada, in: outage.acme.id, repo: repo)
        html = await ada.html
        #expect(names(html) == ["API", "Shop", "Blog", "Docs"])
        #expect(html.contains("<b>sam@vigie.test</b>"))
        #expect(html.contains("<b>rex@vigie.test</b>"))
        #expect(html.contains("1 not taken yet"))
    }
}
