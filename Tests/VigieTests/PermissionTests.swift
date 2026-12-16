import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("Each role can do exactly what the table says")
func permissionTable() {
    let table: [Membership.Role: Set<Permission>] = [
        .admin: [.manageMembers, .manageMonitors, .viewAudit, .actOnIncident, .manageOnCall],
        .responder: [.manageMonitors, .receiveAlerts, .actOnIncident],
        .observer: [.viewAudit],
    ]
    for role in Membership.Role.allCases {
        for permission in Permission.allCases {
            #expect(role.can(permission) == table[role]?.contains(permission), "\(role) and \(permission)")
        }
    }
}

@Test("An observer reads the monitors and changes none, on the page or by request")
func observersCannotChangeMonitors() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let (olive, token) = try await AccountsContext(repo: repo).register(
            email: "olive@vigie.test", password: "a-long-password", organization: "Olive's own"
        )
        let observer = try await addMember(olive, to: acme, role: .observer, in: repo)

        let olives = MonitorsContext(member: Member(user: olive, membership: observer), repo: repo)
        #expect(try await olives.list().map(\.id) == [shop.id])
        let changes = try FormValues(["name": "Renamed", "kind": "http", "url": "https://shop.example"]).decode(Monitor.editable)
        for attempt in [
            { _ = try await olives.create(changes) },
            { _ = try await olives.update(shop.id, with: changes) },
            { try await olives.archive(shop.id, reason: "Why not") },
        ] as [@Sendable () async throws -> Void] {
            let error = await #expect(throws: NexusHTTPError.self) { try await attempt() }
            #expect(error?.status == .forbidden)
        }
        #expect(try await repo.get(Monitor.self, id: shop.id)?.name == "Shop")

        // The monitor's page opens in its organization, without its controls; a request
        // that changes it anyway is refused.
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(olive, token: token)
        let page = try await browser.get("/monitors/\(shop.id)")
        #expect(page.status.code == 200)
        #expect(page.text.contains("Shop"))
        #expect(!page.text.contains("?archive"))
        let refused = try await browser.post("/monitors/\(shop.id)", form: [
            "_method": "PUT", "name": "Renamed", "kind": "http", "url": "https://shop.example", "_csrf_token": csrf(page),
        ])
        #expect(refused.status.code == 403)
        #expect(try await repo.get(Monitor.self, id: shop.id)?.name == "Shop")

        // In Acme, the list shows the monitor without the new monitor form or its buttons.
        let own = try await browser.get("/monitors")
        #expect(own.text.contains("New monitor"))
        _ = try await browser.post("/organizations/\(acme.id)/current", form: ["_csrf_token": csrf(own)])
        let list = try await browser.get("/monitors")
        #expect(list.text.contains("Shop"))
        #expect(!list.text.contains("New monitor"))
        #expect(!list.text.contains("Edit Shop"))
        #expect(!list.text.contains("Archive Shop"))
        await app.shutdown()
    }
}

@Test("The switcher changes the organization the monitors page shows, among the user's own")
func switchingOrganization() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        // Accounts in the order other tests create them: parallel tests share the database,
        // and taking the same emails in another order can deadlock their transactions.
        let (ada, token) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let bob = try await makeUser("bob@vigie.test", in: repo)
        let globex = try await makeOrganization("Globex", admin: bob, in: repo)
        _ = try await makeMonitor("Globex shop", for: bob, in: repo)
        let stranger = try await makeOrganization("Initech", admin: makeUser("eve@vigie.test", in: repo), in: repo)
        try await addMember(ada, to: globex, role: .responder, in: repo)

        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        // She lands in her oldest membership, and the nav offers the other one.
        let acmePage = try await browser.get("/monitors")
        #expect(acmePage.text.contains(#"<span class="org-name">"#) == false)
        #expect(acmePage.text.contains(#"<span class="org-label">Acme</span></summary>"#))
        #expect(acmePage.text.contains("/organizations/\(globex.id)/current"))
        #expect(!acmePage.text.contains("Globex shop"))

        let switched = try await browser.post("/organizations/\(globex.id)/current", form: ["_csrf_token": csrf(acmePage)])
        #expect(switched.header("Location") == "/monitors")
        let globexPage = try await browser.get("/monitors")
        #expect(globexPage.text.contains("Globex shop"))
        #expect(globexPage.text.contains(#"<span class="org-label">Globex</span></summary>"#))
        #expect(globexPage.text.contains("/status/\(globex.id)"))

        let refused = try await browser.post("/organizations/\(stranger.id)/current", form: ["_csrf_token": csrf(globexPage)])
        #expect(refused.status.code == 404)
        #expect(try await browser.get("/monitors").text.contains("Globex shop"))
        await app.shutdown()
    }
}

@Test("A monitor's page opens in the monitor's organization, for its members only")
func recordPagesFollowTheRecordsOrganization() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        // Ada works in Acme, her oldest membership; the link in an alert points to Globex.
        let (ada, token) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let bob = try await makeUser("bob@vigie.test", in: repo)
        let globex = try await makeOrganization("Globex", admin: bob, in: repo)
        let shop = try await makeMonitor("Globex shop", for: bob, in: repo)
        try await addMember(ada, to: globex, role: .responder, in: repo)
        let (_, eveToken) = try await AccountsContext(repo: repo).register(
            email: "eve@vigie.test", password: "a-long-password", organization: "Initech"
        )

        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        let page = try await browser.get("/monitors/\(shop.id)")
        #expect(page.status.code == 200)
        #expect(page.text.contains("Globex shop"))
        #expect(page.text.contains(#"href="/monitors/\#(shop.id)?archive""#))

        let eve = app.browser()
        await eve.signIn(token: eveToken)
        #expect(try await eve.get("/monitors/\(shop.id)").status.code == 404)
        await app.shutdown()
    }
}

@Test("An open page shows Access removed once the reader's membership ends")
func openPagesLoseAccessOnDeactivation() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let membership = try await addMember(rex, to: acme, role: .responder, in: repo)
        let conn = Connection(request: HTTPRequest(method: .get, scheme: "http", authority: "vigie.test", path: "/monitors"))
            .assign(RepositoryKey.self, value: repo)
            .setCurrentUser(rex)
            .putSessionValue(OrganizationsContext.sessionKey, acme.id.uuidString)

        let list = MonitorsLive()
        let listState = try await list.mount(conn, context: LiveContext())
        #expect(list.render(listState).html.contains("Shop"))
        let show = MonitorLive()
        let showState = try await show.mount(conn, context: LiveContext(parameters: ["id": shop.id.uuidString]))
        #expect(show.render(showState).html.contains("Shop"))

        _ = try await repo.update(Membership.self, id: membership.id, Changes<Membership>().setting(\.deactivatedAt, to: .now))

        // The next check refreshes both pages; an event on the list acts no more.
        for html in try await [
            list.render(list.handleInfo(.checked, state: listState, conn: conn)).html,
            show.render(show.handleInfo(.checked, state: showState, conn: conn)).html,
            list.render(list.handleEvent(LiveEvent(name: "delete", values: ["id": [shop.id.uuidString]]), state: listState, conn: conn)).html,
        ] {
            #expect(html.contains("Access removed"))
            #expect(!html.contains("Shop"))
        }
        #expect(try await repo.get(Monitor.self, id: shop.id) != nil)
    }
}
