import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme's fleet: Shop and Shop API are down, Blog is up and slow, Backups is a heartbeat,
/// Docs waits for its first check, and Mail is in maintenance. Inserted as Vigie stores them,
/// one minute apart in that order.
private func fleet(in repo: any Repo) async throws -> (ada: User, acme: Organization, monitors: [String: Monitor]) {
    let ada = try await makeUser("ada@vigie.test", in: repo)
    let acme = try await makeOrganization("Acme", admin: ada, in: repo)
    let rows: [(name: String, url: String, kind: String, status: String?, latency: Int?)] = [
        ("Shop", "https://shop.acme.test", "http", "down", nil),
        ("Shop API", "https://api.acme.test/cart", "http", "down", nil),
        ("Blog", "https://blog.acme.test", "http", "up", 900),
        ("Backups", "", "heartbeat", "up", nil),
        ("Status", "https://status.acme.test", "http", "up", 120),
        ("Docs", "https://docs.acme.test", "http", nil, nil),
        ("Mail", "https://mail.acme.test", "http", Check.maintenance, 80),
    ]
    var monitors: [String: Monitor] = [:]
    for (index, row) in rows.enumerated() {
        var monitor = Monitor()
        monitor.organizationId = acme.id
        monitor.name = row.name
        monitor.kind = row.kind
        monitor.url = row.url
        monitor.periodMinutes = row.kind == "heartbeat" ? 60 : nil
        monitor.lastStatus = row.status
        monitor.lastLatencyMs = row.latency
        monitor.lastFailure = row.status == "down" ? "HTTP 503" : nil
        let saved = try await repo.insert(monitor)
        try await sql("UPDATE monitors SET created_at = now() - interval '\(60 - index) minutes' WHERE id = '\(saved.id)'", in: repo)
        monitors[row.name] = saved
    }
    return (ada, acme, monitors)
}

private func names(_ html: String) -> [String] {
    html.matches(of: /class="mon-name"[^>]*>([^<]+)</).map { String($0.1) }
}

private func toolbar(_ q: String, kind: String = "", sort: String = "") -> LiveEvent {
    LiveEvent(name: "filter", values: ["q": [q], "kind": [kind], "sort": [sort]])
}

@Test("The list searches names and addresses, keeps one kind, and shows one state from its tally; the URL follows")
func monitorsListFilters() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme, _) = try await fleet(in: repo)
        let list = try await connect(MonitorsLive(), at: "/monitors", as: ada, in: acme.id, repo: repo)
        #expect(await list.html.contains(#"id="monitor-filters""#))
        #expect(await list.html.contains(#"placeholder="Search by name or address""#))
        // The status page is in the menu; the list no longer offers it.
        #expect(await !list.html.contains("public status page"))

        // By name, and by address: "cart" is only in Shop API's URL.
        let shop = try await list.handle(toolbar(" shop "))
        #expect(shop.navigation == LiveNavigation(kind: .replace, url: "/monitors?q=shop"))
        #expect(names(await list.html) == ["Shop", "Shop API"])
        #expect(await list.html.contains("2 of 7 monitors"))
        _ = try await list.handle(toolbar("CART"))
        #expect(names(await list.html) == ["Shop API"])

        _ = try await list.handle(toolbar("", kind: "heartbeat"))
        #expect(names(await list.html) == ["Backups"])
        #expect(await list.html.contains("1 of 7 monitors"))

        // The tally shows one state, then all of them again.
        _ = try await list.handle(LiveEvent(name: "clear-filters"))
        #expect(names(await list.html).count == 7)
        let down = try await list.handle(LiveEvent(name: "state", values: ["state": ["down"]]))
        #expect(down.navigation == LiveNavigation(kind: .replace, url: "/monitors?status=down"))
        #expect(names(await list.html) == ["Shop", "Shop API"])
        #expect(await list.html.contains(#"aria-pressed="true""#))
        // Every count stays in the tally.
        #expect(await list.html.contains(#"<span class="v">3</span>"#))
        _ = try await list.handle(LiveEvent(name: "state", values: ["state": ["down"]]))
        #expect(names(await list.html).count == 7)
        #expect(await !list.html.contains(#"aria-pressed="true""#))

        // A state with nobody in it says so.
        _ = try await list.handle(toolbar("blog"))
        _ = try await list.handle(LiveEvent(name: "state", values: ["state": ["down"]]))
        #expect(await list.html.contains("No monitor that matches is down."))
    }
}

@Test("A search that matches nothing says so; a URL carries the filter, + and & included")
func monitorsListFilterURLs() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme, _) = try await fleet(in: repo)
        let none = try await connect(MonitorsLive(), at: "/monitors?q=nothing", as: ada, in: acme.id, repo: repo)
        #expect(await none.html.contains("No monitor matches “nothing”"))
        #expect(await !none.html.contains(#"class="list""#))
        #expect(await none.html.contains(#"value="nothing""#))

        let filter = MonitorFilter(search: "a+b & c", state: "up", kind: "http", sort: .slowest)
        #expect(filter.path(page: 2) == "/monitors?q=a%2Bb%20%26%20c&status=up&kind=http&sort=slowest&page=2")
        let location = try #require(LiveLocation(url: filter.path(page: 2)))
        #expect(MonitorFilter().updated(from: location) == filter)
        // A URL without a key keeps it: a modal's URL carries none.
        #expect(filter.updated(from: try #require(LiveLocation(url: "/monitors?peek=x"))) == filter)
        // An unknown state, kind or order is no filter.
        let odd = MonitorFilter().updated(from: try #require(LiveLocation(url: "/monitors?status=gone&kind=ftp&sort=random")))
        #expect(odd == MonitorFilter())
    }
}

@Test("Each group sorts as the reader asks; a refined list doesn't fold its up monitors")
func monitorsListSorts() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme, _) = try await fleet(in: repo)
        for index in 0 ..< 4 {
            _ = try await makeMonitorIn(acme, name: "Zone \(index)", status: "up", latency: 10, in: repo)
        }
        let list = try await connect(MonitorsLive(), at: "/monitors", as: ada, in: acme.id, repo: repo)
        // Something is down: the 7 up monitors fold to 3.
        #expect(await list.html.contains("4 more up"))

        _ = try await list.handle(toolbar("", sort: "slowest"))
        #expect(await !list.html.contains("more up"))
        let slowest = names(await list.html)
        // Blog, 900 ms, first of the up ones; the heartbeat, which never answers, last.
        #expect(slowest.firstIndex(of: "Blog")! < slowest.firstIndex(of: "Status")!)
        #expect(slowest.last == "Backups")
        #expect(await list.html.contains("Slowest first"))

        _ = try await list.handle(toolbar("", sort: "newest"))
        let newest = names(await list.html)
        #expect(Array(newest.prefix(2)) == ["Shop API", "Shop"])
        #expect(newest.suffix(7).first == "Zone 3")

        _ = try await list.handle(toolbar("", sort: "name"))
        #expect(Array(names(await list.html).suffix(7)) == ["Backups", "Blog", "Status", "Zone 0", "Zone 1", "Zone 2", "Zone 3"])
    }
}

@Test("Opening a monitor and closing it keeps the list as the reader filtered it")
func monitorsListKeepsItsFilter() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme, monitors) = try await fleet(in: repo)
        let list = try await connect(MonitorsLive(), at: "/monitors?q=shop", as: ada, in: acme.id, repo: repo)
        let shop = try #require(monitors["Shop"])
        _ = try await list.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/monitors?peek=\(shop.id)"]]))
        #expect(await list.html.contains(#"id="monitors-modal""#))
        #expect(names(await list.html) == ["Shop", "Shop API"])
        let closed = try await list.handle(LiveEvent(name: "close-modal"))
        #expect(closed.navigation == LiveNavigation(kind: .patch, url: "/monitors?q=shop"))
    }
}

@Test("Archived monitors have a page of their own: who archived each one, when and why")
func archivedMonitorsPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let accounts = AccountsContext(repo: repo)
        let (ada, token) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        let empty = try await browser.get("/monitors/archived")
        #expect(empty.status == .ok)
        #expect(empty.text.contains("Nothing archived"))

        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let context = try await monitors(of: ada, in: repo)
        try await context.archive(shop.id, reason: "The shop closed")
        let page = try await browser.get("/monitors/archived")
        #expect(page.text.contains("<h1>Archived monitors</h1>"))
        #expect(page.text.contains(#"<a href="/monitors/\#(shop.id)"><strong>Shop</strong></a>"#))
        #expect(page.text.contains("The shop closed"))
        #expect(page.text.contains("ada@vigie.test"))
        #expect(page.text.contains("1 monitor. Vigie no longer checks them"))
        // Its page still opens, with its history.
        #expect(try await browser.get("/monitors/\(shop.id)").status == .ok)
        await app.shutdown()
    }
}

@Test("The organization opens in tabs: members, escalation with who gets alerts, and admins' API tokens")
func organizationTabs() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)

        let members = try await connect(OrganizationLive(), at: "/organization", as: ada, in: acme.id, repo: repo)
        #expect(await members.html.contains(#"<a href="/organization" aria-current="page" esw-patch>Members</a>"#))
        #expect(await members.html.contains(#"id="members-title""#))
        #expect(await !members.html.contains("<h2>Escalation</h2>"))
        #expect(await members.html.contains(#"href="/organization/audit" aria-current="false" esw-navigate"#))

        _ = try await members.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/escalation"]]))
        #expect(await members.html.contains(#"<a href="/organization/escalation" aria-current="page" esw-patch>Escalation</a>"#))
        #expect(await members.html.contains("<h2>Escalation</h2>"))
        #expect(await members.html.contains("rex@vigie.test: every incident and certificate alert"))
        #expect(await !members.html.contains(#"id="members-title""#))
        // A modal over a tab closes back to it.
        _ = try await members.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/escalation?escalation"]]))
        let closed = try await members.handle(LiveEvent(name: "close-modal"))
        #expect(closed.navigation == LiveNavigation(kind: .patch, url: "/organization/escalation"))

        _ = try await members.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/tokens"]]))
        #expect(await members.html.contains("<h2>API tokens</h2>"))
        #expect(await members.html.contains("No token yet."))

        // An observer has no tokens tab: its URL shows the members.
        let observer = try await connect(OrganizationLive(), at: "/organization/tokens", as: olive, in: acme.id, repo: repo)
        #expect(await !observer.html.contains("<h2>API tokens</h2>"))
        #expect(await observer.html.contains(#"id="members-title""#))
        #expect(await !observer.html.contains(#"href="/organization/tokens""#))
        #expect(await observer.html.contains(#"href="/organization/audit""#))
        // A responder doesn't read the audit log.
        let responder = try await connect(OrganizationLive(), at: "/organization", as: rex, in: acme.id, repo: repo)
        #expect(await !responder.html.contains(#"href="/organization/audit""#))
    }
}

@Test("The audit log searches, keeps one person, one kind of change and a range of days; the export takes the same filter")
func auditLogFilters() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .admin, in: repo)
        let subject = (type: "monitor", id: "m1")
        // The trail is append-only: an event from November goes in already dated.
        try await sql("""
        INSERT INTO audit_events (organization_id, actor_id, actor_email, action, subject_type, subject_id, details, created_at)
        VALUES ('\(acme.id)', '\(ada.id)', 'ada@vigie.test', 'monitor.created', 'monitor', 'm1', '{"name":"Shop"}', '2026-11-02 10:00+00')
        """, in: repo)
        try await AuditLog.record("monitor.archived", by: olive, organization: acme.id, subject: subject, details: ["name": "Shop"], reason: "Closed", in: repo)
        try await AuditLog.record("member.invited", by: olive, organization: acme.id, subject: ("invitation", "i1"), details: ["email": "max@acme.test"], in: repo)
        try await AuditLog.record("maintenance.ended", by: nil, organization: acme.id, subject: ("maintenance", "w1"), in: repo)

        let log = try await connect(AuditLive(), at: "/organization/audit", as: ada, in: acme.id, repo: repo)
        #expect(await log.html.contains("5 events"))
        #expect(await log.html.contains(#"<a href="/organization/audit" aria-current="page" esw-navigate>Audit log</a>"#))

        // The details: Shop's two events.
        let shop = try await log.handle(LiveEvent(name: "filter", values: ["q": ["shop"], "who": [""], "what": [""], "from": [""], "to": [""], "order": [""]]))
        #expect(shop.navigation == LiveNavigation(kind: .replace, url: "/organization/audit?q=shop"))
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?q=shop"]]))
        #expect(await log.html.contains("2 events match"))
        // What the log calls an action finds it too.
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?q=Archived%20a%20monitor"]]))
        #expect(await log.html.contains("1 event matches"))
        #expect(await log.html.contains("monitor.archived"))

        // Olive's, then Vigie's own, then the members' changes.
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?who=\(olive.id)"]]))
        #expect(await log.html.contains("2 events match"))
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?who=vigie"]]))
        #expect(await log.html.contains("1 event matches"))
        #expect(await log.html.contains("maintenance.ended"))
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?what=members"]]))
        #expect(await log.html.contains("1 event matches"))
        #expect(await log.html.contains("member.invited"))

        // November: only Shop's creation. Oldest first turns the whole log around.
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?from=2026-11-01&to=2026-11-30"]]))
        #expect(await log.html.contains("1 event matches"))
        #expect(await log.html.contains("monitor.created"))
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?order=oldest"]]))
        let html = await log.html
        #expect(try #require(html.range(of: "monitor.created")).lowerBound < #require(html.range(of: "maintenance.ended")).lowerBound)

        // Nothing matches: the log says so.
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?q=nobody"]]))
        #expect(await log.html.contains("No change matches"))

        // The export: what the log shows, from the organization's first day.
        let filter = AuditFilter(search: "shop", who: olive.id.uuidString)
        let path = filter.exportPath(start: acme.createdAt, today: .now)
        #expect(path.hasPrefix("/organization/audit/export.csv?q=shop&who=\(olive.id)&from=\(UTC.day(acme.createdAt))&to="))
        let conn = try await AuditController.export(request(path, as: ada, in: acme.id, repo: repo))
        let csv = try await streamed(conn)
        #expect(csv.contains("monitor.archived"))
        #expect(!csv.contains("monitor.created"))
        #expect(!csv.contains("member.invited"))
        let exported = try await repo.query(AuditEvent.self).where { $0.action == "audit.exported" }.first()
        #expect(exported?.details.contains(#""search":"shop""#) == true)
        #expect(exported?.details.contains(#""who":"olive@vigie.test""#) == true)
    }
}

/// A monitor of `organization`, as Vigie stores one that's been checked.
private func makeMonitorIn(_ organization: Organization, name: String, status: String, latency: Int?, in repo: any Repo) async throws -> Monitor {
    var monitor = Monitor()
    monitor.organizationId = organization.id
    monitor.name = name
    monitor.kind = "http"
    monitor.url = "https://\(name.lowercased().replacingOccurrences(of: " ", with: "-")).acme.test"
    monitor.lastStatus = status
    monitor.lastLatencyMs = latency
    return try await repo.insert(monitor)
}
