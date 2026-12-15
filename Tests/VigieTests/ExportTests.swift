import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Keeps what a streamed response writes. RoostTest can't read a `sendChunked` body
/// (FRICTIONS #63), so the tests run its producer themselves.
private struct Collector: ResponseBodyWriter {
    var data = Data()

    mutating func write(_ data: Data) async throws {
        self.data.append(data)
    }
}

func streamed(_ conn: Connection) async throws -> String {
    guard case .producer(let produce) = conn.responseBody else { return "" }
    var writer: any ResponseBodyWriter = Collector()
    try await produce(&writer)
    return String(decoding: (writer as? Collector)?.data ?? Data(), as: UTF8.self)
}

private func utc(_ text: String) -> Date {
    // "2026-11-12 10:30"
    let parts = text.split(separator: " ")
    let day = UTC.day(String(parts[0]))!
    let time = parts.count > 1 ? parts[1].split(separator: ":").compactMap { Double($0) } : [0, 0]
    return day.addingTimeInterval(time[0] * 3600 + time[1] * 60)
}

private func entry(_ kind: IncidentEntry.Kind, at time: String) -> IncidentEntry {
    var entry = IncidentEntry()
    entry.kind = kind
    entry.authorEmail = "Vigie"
    entry.createdAt = utc(time)
    return entry
}

/// Writes rows the app never writes back in time, such as last month's feed.
func sql(_ statement: String, in repo: any Repo) async throws {
    try await repo.executeRawSQL(statement)
}

// MARK: - Post-mortem

@Test("Outages run from each opening or relapse to the next recovery, or to closing without recovery")
func outagesFollowTheFeed() {
    let relapse = [entry(.opened, at: "2026-11-12 10:00"), entry(.alertDelivered, at: "2026-11-12 10:00"),
                   entry(.recovered, at: "2026-11-12 10:05"), entry(.downAgain, at: "2026-11-12 10:30"),
                   entry(.note, at: "2026-11-12 10:35"), entry(.recovered, at: "2026-11-12 10:40")]
    #expect(IncidentLog.outages(in: relapse).map(\.duration) == [300, 600])

    let gone = [entry(.opened, at: "2026-11-12 10:00"), entry(.closedUnrecovered, at: "2026-11-12 10:20")]
    #expect(IncidentLog.outages(in: gone).map(\.duration) == [1200])

    let ongoing = [entry(.opened, at: "2026-11-12 10:00")]
    #expect(IncidentLog.outages(in: ongoing, until: utc("2026-11-12 10:07")).map(\.duration) == [420])
}

@Test("A closed incident's post-mortem prints as a page and downloads as Markdown; an open one has none")
func postmortemOfAClosedIncident() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let accounts = AccountsContext(repo: repo)
        let (ada, adaToken) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
        let acme = try #require(try await OrganizationsContext(repo: repo).organizations(of: ada.id).first)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, external: true, in: repo)
        let (eve, eveToken) = try await accounts.register(email: "eve@vigie.test", password: "a-long-password", organization: "Initech")
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        try await uptime.record("up", latency: 30, for: shop)
        try await uptime.record("down", for: #require(try await repo.get(Monitor.self, id: shop.id)))
        let id = try #require(try await repo.query(Incident.self).where { $0.monitorId == shop.id }.first()).id
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: adaToken)

        // Open: no post-mortem yet.
        #expect(try await browser.get("/incidents/\(id)/postmortem").status == .conflict)

        let rexs = try await IncidentsContext(member: #require(Member.of(rex, in: acme.id, repo: repo)), repo: repo)
        try await rexs.take(id)
        try await rexs.note(id, "Restarting the pods\nThe load balancer looks fine")
        try await uptime.record("up", latency: 30, for: #require(try await repo.get(Monitor.self, id: shop.id)))
        try await rexs.close(id, cause: "A bad deploy, rolled back")

        let page = try await browser.get("/incidents/\(id)/postmortem")
        #expect(page.status == .ok)
        #expect(page.text.contains("<h1>Shop incident</h1>"))
        #expect(page.text.contains("A bad deploy, rolled back"))
        #expect(page.text.contains("rex@vigie.test (Responder, external)"))
        #expect(page.text.contains(#"<body class="light">"#))

        let file = try await browser.get("/incidents/\(id)/postmortem.md")
        #expect(file.status == .ok)
        let day = UTC.day(Date.now)
        #expect(file.headers[HTTPField.Name("Content-Disposition")!] == "attachment; filename=\"shop-incident-\(day).md\"")
        #expect(file.headers[.contentType]?.hasPrefix("text/markdown") == true)
        let markdown = file.text
        #expect(markdown.hasPrefix("# Post-mortem: Shop incident\n"))
        #expect(markdown.contains("- **Taken by:** rex@vigie.test\n"))
        #expect(markdown.contains("## Cause\n\nA bad deploy, rolled back\n"))
        #expect(markdown.contains("## Who took part\n\n- rex@vigie.test (Responder, external)\n"))
        #expect(markdown.contains("rex@vigie.test (Responder, external): Restarting the pods\n  The load balancer looks fine\n"))
        #expect(markdown.contains("Vigie: Shop stopped answering."))

        // The room links both.
        #expect(try await browser.get("/incidents/\(id)").text.contains(#"href="/incidents/\#(id)/postmortem.md""#))

        let eves = app.browser()
        await eves.signIn(eve, token: eveToken)
        #expect(try await eves.get("/incidents/\(id)/postmortem.md").status == .notFound)
        await app.shutdown()
    }
}

// MARK: - Audit CSV

@Test("A CSV field with a comma, a quote or a line break is quoted, and a formula is defused")
func csvEscapesAndDefusesFormulas() {
    #expect(CSV.line(["plain", "a,b", #"say "hi""#, "=SUM(A1)", "line\nbreak", "@cmd"])
        == "plain,\"a,b\",\"say \"\"hi\"\"\",'=SUM(A1),\"line\nbreak\",'@cmd\r\n")
}

@Test("The audit export streams the chosen days of the trail, page after page, and records itself")
func auditExportStreamsTheTrail() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme & Co", admin: ada, in: repo)
        let id = acme.id.uuidString
        // More than a page, an event from two months ago, and a reason a spreadsheet would mangle.
        try await sql("""
            INSERT INTO audit_events (organization_id, actor_email, action, subject_type, subject_id, details, created_at)
            SELECT '\(id)', 'ada@vigie.test', 'monitor.updated', 'monitor', 'm' || n, '{}', NOW() - INTERVAL '1 day'
            FROM generate_series(1, \(AuditExport.pageSize + 1)) AS n
            """, in: repo)
        try await sql("""
            INSERT INTO audit_events (organization_id, actor_email, action, subject_type, subject_id, details, created_at)
            VALUES ('\(id)', 'ada@vigie.test', 'monitor.created', 'monitor', 'old', '{}', NOW() - INTERVAL '60 days')
            """, in: repo)
        try await AuditLog.record("member.deactivated", by: ada, organization: acme.id, subject: (type: "membership", id: "x"),
                                  reason: "=HYPERLINK(\"evil\"), and more", in: repo)

        let today = UTC.day(.now)
        let from = UTC.day(AuditExport.defaultRange(today: .now).from)
        let conn = try await AuditController.export(request("/organization/audit/export.csv?from=\(from)&to=\(today)", as: ada, in: acme.id, repo: repo))
        #expect(conn.response.headerFields[HTTPField.Name("Content-Disposition")!]
            == "attachment; filename=\"vigie-audit-acme-co-\(from)-to-\(today).csv\"")
        #expect(conn.response.headerFields[.contentType]?.hasPrefix("text/csv") == true)

        let lines = try await streamed(conn).components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.first == "time_utc,actor,action,subject_type,subject_id,reason,details")
        let rows = lines.dropFirst()
        // organization.created, the page and one more, the deactivation, and the export itself.
        #expect(rows.count == 1 + AuditExport.pageSize + 1 + 1 + 1)
        #expect(!rows.contains { $0.contains(",old,") })
        #expect(rows.contains { $0.contains(",\"'=HYPERLINK(\"\"evil\"\"), and more\",") })
        #expect(rows.last?.contains(",audit.exported,organization,\(id),,") == true)

        let trail = try await AuditLog.events(of: acme.id, in: repo)
        #expect(trail.first?.action == "audit.exported")
        #expect(trail.first?.details == #"{"from":"\#(from)","to":"\#(today)"}"#)
    }
}

@Test("Only admins and observers export the trail; days that don't make sense send back to the page")
func auditExportRights() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)

        let error = await #expect(throws: NexusHTTPError.self) {
            try await AuditController.export(request("/organization/audit/export.csv", as: rex, in: acme.id, repo: repo))
        }
        #expect(error?.status == .forbidden)

        for query in ["from=2026-12-10&to=2026-12-01", "from=yesterday", "to=2026-02-30"] {
            let conn = try await AuditController.export(request("/organization/audit/export.csv?\(query)", as: ada, in: acme.id, repo: repo))
            #expect(conn.response.headerFields[.location] == "/organization/audit", "\(query)")
        }
        // Refused exports leave no trace.
        #expect(try await AuditLog.events(of: acme.id, in: repo).map(\.action) == ["organization.created"])

        // Without days: the last 30, today included.
        let conn = try await AuditController.export(request("/organization/audit/export.csv", as: ada, in: acme.id, repo: repo))
        #expect(try await streamed(conn).contains("organization.created"))
    }
}

// MARK: - Uptime report

/// Acme, created on Oct 1st. Shop has watched since Oct 20th; Blog from Nov 1st until its
/// archiving on Nov 15th; Old was archived in October.
private func acmeInNovember(_ repo: any Repo) async throws -> (ada: User, rex: User, acme: Organization, shop: Monitor) {
    let ada = try await makeUser("ada@vigie.test", in: repo)
    let acme = try await makeOrganization("Acme", admin: ada, in: repo)
    let rex = try await makeUser("rex@vigie.test", in: repo)
    try await addMember(rex, to: acme, role: .responder, in: repo)
    let shop = try await makeMonitor("Shop", for: ada, in: repo)
    let blog = try await makeMonitor("Blog", for: ada, in: repo)
    let old = try await makeMonitor("Old", for: ada, in: repo)
    try await sql("UPDATE organizations SET created_at = '2026-10-01 00:00+00' WHERE id = '\(acme.id)'", in: repo)
    try await sql("UPDATE monitors SET created_at = '2026-10-20 00:00+00' WHERE id = '\(shop.id)'", in: repo)
    try await sql("UPDATE monitors SET created_at = '2026-11-01 00:00+00', archived_at = '2026-11-15 00:00+00' WHERE id = '\(blog.id)'", in: repo)
    try await sql("UPDATE monitors SET created_at = '2026-10-01 00:00+00', archived_at = '2026-10-25 00:00+00' WHERE id = '\(old.id)'", in: repo)

    // From Oct 31st 23:50 to Nov 1st 00:20: 20 minutes in November.
    // On Nov 12th: down 30 minutes, back, then down again 15 minutes.
    for (started, feed) in [
        ("2026-10-31 23:50+00", [("opened", "2026-10-31 23:50+00"), ("recovered", "2026-11-01 00:20+00"), ("closed", "2026-11-02 09:00+00")]),
        ("2026-11-12 10:00+00", [("opened", "2026-11-12 10:00+00"), ("recovered", "2026-11-12 10:30+00"),
                                 ("down_again", "2026-11-12 11:00+00"), ("recovered", "2026-11-12 11:15+00"), ("closed", "2026-11-12 12:00+00")]),
    ] {
        let incident = UUID()
        try await sql("""
            INSERT INTO incidents (id, monitor_id, started_at, ended_at, closed_at, cause)
            VALUES ('\(incident)', '\(shop.id)', '\(started)', '\(feed[feed.count - 2].1)', '\(feed.last!.1)', 'A bad deploy')
            """, in: repo)
        for (kind, at) in feed {
            try await sql("""
                INSERT INTO incident_entries (incident_id, kind, author_email, created_at)
                VALUES ('\(incident)', '\(kind)', 'Vigie', '\(at)')
                """, in: repo)
        }
    }
    let reloaded = try #require(try await repo.get(Organization.self, id: acme.id))
    return (ada, rex, reloaded, shop)
}

@Test("The monthly report clips outages to the month and to the time each monitor was watched")
func uptimeReportCountsOutages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (_, _, acme, _) = try await acmeInNovember(repo)
        let november = try #require(Month("2026-11"))
        #expect(november.name == "November 2026")
        #expect(Reports.months(of: acme, now: utc("2026-12-13")).map(\.slug) == ["2026-12", "2026-11", "2026-10"])

        let report = try await Reports.monthly(of: acme, month: november, now: utc("2026-12-13"), in: repo)
        #expect(!report.isPartial)
        // The worst first.
        #expect(report.lines.map(\.monitor.name) == ["Shop", "Blog"])
        let shop = try #require(report.lines.first)
        #expect(shop.monitored == 30 * 86400)
        #expect(shop.downtime == 65 * 60)
        #expect(shop.incidents == 1)
        #expect(shop.longest == 30 * 60)
        #expect(shop.uptimeText == "99.84%")
        #expect(report.lines.last?.monitored == TimeInterval(14 * 86400))
        #expect(report.lines.last?.uptimeText == "100.00%")
        #expect(report.csv == """
            monitor,target,kind,monitored_hours,uptime_percent,downtime_minutes,incidents,longest_outage_minutes,archived\r
            Shop,http://127.0.0.1:9,http,720.0,99.84,65.0,1,30.0,no\r
            Blog,http://127.0.0.1:9,http,336.0,100.00,0.0,0,0.0,yes\r

            """)
        // Blog was archived mid-month: its uptime covers half of it, and the report says so.
        #expect(report.summary == ["Shop: 99.84% up, 1 h 5 min down, 1 incident", "Blog: 100.00% up (until 2026-11-15)"])
        #expect(shop.coverage == "")
        let october = try await Reports.monthly(of: acme, month: #require(Month("2026-10")), now: utc("2026-12-13"), in: repo)
        #expect(october.lines.first { $0.monitor.name == "Shop" }?.coverage == "Since 2026-10-20")
        let page = ReportView(report: october, previous: nil, next: nil).render()
        #expect(page.contains("Since 2026-10-20: the uptime covers that part of the month."))

        // This month, so far.
        #expect(try await Reports.monthly(of: acme, month: november.next, now: utc("2026-12-13"), in: repo).isPartial)
    }
}

@Test("Every member reads the reports; months before the organization or to come have none")
func reportPages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let accounts = AccountsContext(repo: repo)
        let (ada, adaToken) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
        let acme = try #require(try await OrganizationsContext(repo: repo).organizations(of: ada.id).first)
        let (olive, oliveToken) = try await accounts.register(email: "olive@vigie.test", password: "a-long-password", organization: "Olive Labs")
        try await addMember(olive, to: acme, role: .observer, in: repo)
        _ = try await makeMonitor("Shop", for: ada, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: adaToken)
        let month = Month(containing: .now)

        let index = try await browser.get("/reports")
        #expect(index.headers[.location] == "/reports/\(month.slug)")
        let page = try await browser.get("/reports/\(month.slug)")
        #expect(page.status == .ok)
        #expect(page.text.contains("So far: the month isn't over."))
        #expect(page.text.contains(">Shop</a>"))
        #expect(!page.text.contains(month.previous.name))

        let csv = try await browser.get("/reports/\(month.slug).csv")
        #expect(csv.headers[HTTPField.Name("Content-Disposition")!] == "attachment; filename=\"vigie-acme-\(month.slug).csv\"")
        #expect(csv.text.hasPrefix("monitor,target,kind,"))
        for missing in [month.previous.slug, month.next.slug, "2026-13", "soon"] {
            #expect(try await browser.get("/reports/\(missing)").status == .notFound, "\(missing)")
        }

        let olives = app.browser()
        await olives.signIn(olive, token: oliveToken)
        _ = try await olives.post("/organizations/\(acme.id)/current", form: ["_csrf_token": csrf(olives.get("/monitors"))])
        #expect(try await olives.get("/reports/\(month.slug)").text.contains(">Shop</a>"))
        await app.shutdown()
    }
}

@Test("On the 1st, each organization's admins get last month's report, with its CSV attached")
func monthlyReportMail() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        _ = try await acmeInNovember(repo)
        // Initech has no monitor: no report.
        _ = try await makeOrganization("Initech", admin: makeUser("eve@vigie.test", in: repo), in: repo)
        let mailer = TestDelivery()
        try await MonthlyReportJob.send(month: #require(Month("2026-11")), now: utc("2026-12-01 07:00"), repo: repo, mailer: mailer)

        let sent = await mailer.sentEmails
        #expect(sent.map(\.to) == ["ada@vigie.test"])
        let mail = try #require(sent.first)
        #expect(mail.subject == "Acme uptime report: November 2026")
        #expect(mail.body.contains("Shop: 99.84% up, 1 h 5 min down, 1 incident"))
        #expect(mail.body.hasSuffix("/reports/2026-11"))
        #expect(mail.attachments.map(\.filename) == ["vigie-acme-2026-11.csv"])
        let attached = String(decoding: mail.attachments.first?.data ?? Data(), as: UTF8.self)
        #expect(attached.contains("Shop,http://127.0.0.1:9,http,720.0,99.84"))
    }
}

@Test("Once closed, admins and responders write the post-mortem's impact and follow-ups; observers read them; the Markdown has both")
func postmortemWrittenParts() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let accounts = AccountsContext(repo: repo)
        let (ada, adaToken) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme", name: "Ada Moreau")
        let acmeId = try await organization(of: ada, in: repo)
        let acme = try #require(try await repo.get(Organization.self, id: acmeId))
        let (olive, oliveToken) = try await accounts.register(email: "olive@vigie.test", password: "a-long-password", organization: "Olive's", name: "Olive")
        try await addMember(olive, to: acme, role: .observer, in: repo)
        let monitor = try await makeMonitor("Shop", for: ada, in: repo)
        try await UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil).record("down", for: monitor)
        let monitorId = monitor.id
        let incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first()).id
        let adaMember = try #require(try await Member.of(ada, in: acme.id, repo: repo))
        let context = PostmortemContext(member: adaMember, repo: repo)

        // Not before it closes.
        let early = await #expect(throws: NexusHTTPError.self) { try await context.writeImpact(incident, "Nobody could pay.") }
        #expect(early?.status == .conflict)
        try await IncidentsContext(member: adaMember, repo: repo).close(incident, cause: "A bad deploy.")

        let browser = app.browser()
        await browser.signIn(ada, token: adaToken)
        _ = try await browser.post("/organizations/\(acme.id)/current", form: [:])
        let page = try await browser.get("/incidents/\(incident)/postmortem")
        #expect(page.text.contains("Nobody has written what customers went through yet"))
        #expect(page.text.contains("Write the impact"))

        let long = try await browser.post("/incidents/\(incident)/impact", form: ["impact": String(repeating: "a", count: 2001), "_csrf_token": csrf(page)])
        #expect(long.status == .unprocessableContent)
        #expect(long.text.contains("Keep the impact under 2,000 characters"))
        let saved = try await browser.post("/incidents/\(incident)/impact", form: ["impact": "Checkouts failed for 31 minutes.", "_csrf_token": csrf(page)])
        #expect(saved.header("Location") == "/incidents/\(incident)/postmortem#impact")

        let blank = try await browser.post("/incidents/\(incident)/follow-ups", form: ["title": " ", "owner": "", "_csrf_token": csrf(page)])
        #expect(blank.text.contains("Say what needs doing"))
        let stranger = try await browser.post("/incidents/\(incident)/follow-ups", form: ["title": "Fix it", "owner": UUID().uuidString, "_csrf_token": csrf(page)])
        #expect(stranger.text.contains("Choose a member of the organization"))
        _ = try await browser.post("/incidents/\(incident)/follow-ups", form: ["title": "Roll deploys out by region", "owner": ada.id.uuidString, "_csrf_token": csrf(page)])
        _ = try await browser.post("/incidents/\(incident)/follow-ups", form: ["title": "Alert on the error rate", "owner": "", "_csrf_token": csrf(page)])
        let first = try #require(try await repo.query(FollowUp.self).where { $0.title == "Roll deploys out by region" }.first())
        let ticked = try await browser.post("/incidents/\(incident)/follow-ups/\(first.id)", form: ["_csrf_token": csrf(page)])
        #expect(ticked.header("Location") == "/incidents/\(incident)/postmortem#follow-ups")
        #expect(try await repo.get(FollowUp.self, id: first.id)?.doneBy == ada.id)

        let after = try await browser.get("/incidents/\(incident)/postmortem")
        #expect(after.text.contains("Checkouts failed for 31 minutes."))
        #expect(after.text.contains("1 of 2 still to do"))
        #expect(after.text.contains("Ada Moreau · Done "))
        #expect(after.text.contains("Nobody yet"))

        let markdown = try await browser.get("/incidents/\(incident)/postmortem.md").text
        #expect(markdown.contains("## Impact\n\nCheckouts failed for 31 minutes.\n"))
        #expect(markdown.contains(#/- \[x\] Roll deploys out by region \(Ada Moreau, done \d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC\)/#))
        #expect(markdown.contains("- [ ] Alert on the error rate (nobody yet)"))

        // An observer reads it all, without the forms; a request that writes anyway is refused.
        let observer = app.browser()
        await observer.signIn(olive, token: oliveToken)
        _ = try await observer.post("/organizations/\(acme.id)/current", form: [:])
        let read = try await observer.get("/incidents/\(incident)/postmortem")
        #expect(read.text.contains("Roll deploys out by region"))
        #expect(!read.text.contains("Write the impact") && !read.text.contains("Edit the impact"))
        #expect(!read.text.contains(#"action="/incidents/\#(incident)/follow-ups""#))
        let refused = try await observer.post("/incidents/\(incident)/impact", form: ["impact": "Nothing", "_csrf_token": csrf(read)])
        #expect(refused.status == .forbidden)
    }
}
