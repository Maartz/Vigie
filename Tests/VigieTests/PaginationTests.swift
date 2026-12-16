import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("A page says where it is; past the last page a list shows the last one, the API none")
func paginationMath() {
    var pagination = Pagination(size: 25, total: 120)
    #expect(pagination.pages == 5)
    #expect(pagination.range == "1–25 of 120")
    #expect(!pagination.hasPrevious && pagination.hasNext)
    pagination.number = 5
    #expect(pagination.range == "101–120 of 120")
    #expect(pagination.hasPrevious && !pagination.hasNext)
    #expect(Pagination(size: 25).pages == 1)
    #expect(Pagination(size: 25).range == "None")
}

/// Acme with `count` monitors, the ones at `down` down, inserted as Vigie stores them.
private func acme(monitors count: Int, down: Set<Int> = [], in repo: any Repo) async throws -> (ada: User, acme: Organization) {
    let ada = try await makeUser("ada@vigie.test", in: repo)
    let acme = try await makeOrganization("Acme", admin: ada, in: repo)
    for index in 0 ..< count {
        var monitor = Monitor()
        monitor.organizationId = acme.id
        monitor.name = String(format: "Site %03d", index)
        monitor.kind = "http"
        monitor.url = "https://site-\(index).example.com"
        monitor.lastStatus = down.contains(index) ? "down" : "up"
        monitor.lastLatencyMs = down.contains(index) ? nil : 100 + index
        monitor.lastFailure = down.contains(index) ? "HTTP 503" : nil
        _ = try await repo.insert(monitor)
    }
    return (ada, acme)
}

private func rows(_ html: String) -> [String] {
    html.matches(of: /class="mon-name"[^>]*>(Site \d{3})</).map { String($0.1) }
}

private func visit(_ url: String, _ list: LiveSession<Connected<MonitorsLive>>) async throws {
    _ = try await list.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": [url]]))
}

@Test("While something is down, the list shows it first and folds the up monitors; shown all, they page by name")
func monitorsListPages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme) = try await acme(monitors: 30, down: [12, 27], in: repo)
        let list = try await connect(MonitorsLive(), at: "/monitors", as: ada, in: acme.id, repo: repo)
        // None failed in the hour: the first three by name stay in sight.
        #expect(rows(await list.html) == ["Site 012", "Site 027", "Site 000", "Site 001", "Site 002"])
        #expect(await list.html.contains("30 monitors"))
        #expect(await list.html.contains("25 more up"))
        #expect(await !list.html.contains(#"class="pager""#))

        // All of them: 25 a page, by name, under the two down.
        try await visit("/monitors?up=all", list)
        #expect(rows(await list.html).count == 27)
        #expect(await list.html.contains("1–25 of 28"))
        #expect(await list.html.contains(#"href="/monitors?page=2""#))
        #expect(await list.html.contains("Fold them"))

        // Page 2: the last three. Opening a monitor and closing it stays there.
        try await visit("/monitors?page=2", list)
        #expect(rows(await list.html) == ["Site 012", "Site 027", "Site 026", "Site 028", "Site 029"])
        try await visit("/monitors?peek=\(UUID())", list)
        #expect(await list.html.contains("26–28 of 28"))
        let closed = try await list.handle(LiveEvent(name: "close-modal", values: [:]))
        #expect(closed.navigation == LiveNavigation(kind: .patch, url: "/monitors?page=2"))

        // Folded again, then past the last page: the last one.
        try await visit("/monitors?up=few", list)
        #expect(await list.html.contains("25 more up"))
        let far = try await connect(MonitorsLive(), at: "/monitors?page=9&up=all", as: ada, in: acme.id, repo: repo)
        #expect(await far.html.contains("26–28 of 28"))
    }
}

@Test("Up monitors that all fit in sight don't fold")
func fewUpDontFold() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme) = try await acme(monitors: 4, down: [0], in: repo)
        let list = try await connect(MonitorsLive(), at: "/monitors", as: ada, in: acme.id, repo: repo)
        #expect(rows(await list.html) == ["Site 000", "Site 001", "Site 002", "Site 003"])
        #expect(await list.html.contains(#"<span class="grp-x">By name</span>"#))
        #expect(await !list.html.contains("more up"))
    }
}

@Test("Folded, the up monitors in sight are those that failed last")
func foldedUpFailedLast() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme) = try await acme(monitors: 10, down: [0], in: repo)
        let sites = try await repo.query(Monitor.self).orderBy(\.name, .asc).all()
        for (site, minutesAgo) in [(sites[7], 30), (sites[4], 5), (sites[9], 50)] {
            var check = Check()
            check.monitorId = site.id
            check.status = "down"
            check.failure = "HTTP 503"
            check.createdAt = .now.addingTimeInterval(TimeInterval(-minutesAgo * 60))
            _ = try await repo.insert(check)
        }
        let list = try await connect(MonitorsLive(), at: "/monitors", as: ada, in: acme.id, repo: repo)
        #expect(rows(await list.html) == ["Site 000", "Site 004", "Site 007", "Site 009"])
        #expect(await list.html.contains("6 more up"))
    }
}

@Test("The audit log shows 25 events a page, newest first")
func auditPages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme) = try await acme(monitors: 0, in: repo)
        for index in 0 ..< 60 {
            try await AuditLog.record(
                "monitor.updated", by: ada, organization: acme.id, subject: ("monitor", "m\(index)"),
                details: ["monitor": String(format: "Site %03d", index)], in: repo
            )
        }
        // 61 events with the organization's creation.
        let log = try await connect(AuditLive(), at: "/organization/audit", as: ada, in: acme.id, repo: repo)
        #expect(await log.html.contains("1–25 of 61"))
        #expect(await log.html.contains("monitor: Site 059"))
        #expect(await !log.html.contains("monitor: Site 034"))
        _ = try await log.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/audit?page=3"]]))
        #expect(await log.html.contains("51–61 of 61"))
        #expect(await log.html.contains("monitor: Site 009"))
        #expect(await !log.html.contains("monitor: Site 059"))
    }
}

@Test("The API pages monitors and incidents with ?page= and ?per_page=; a page past the last is empty")
func apiPages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme) = try await acme(monitors: 5, in: repo)
        let admin = try await OrganizationsContext(member: #require(Member.of(ada, in: acme.id, repo: repo)), repo: repo)
        let secret = try await admin.createToken(name: "Script", access: .read).secret
        let headers = ["Authorization": "Bearer \(secret)"]
        let app = try await TestApp(Vigie.self, repository: repo)

        let first = try await app.get("/api/v1/monitors?per_page=2", headers: headers)
        #expect((first.json["monitors"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["Site 000", "Site 001"])
        let page = try #require(first.json["page"] as? [String: Any])
        #expect(page["number"] as? Int == 1)
        #expect(page["per_page"] as? Int == 2)
        #expect(page["total"] as? Int == 5)
        #expect(page["pages"] as? Int == 3)

        let last = try await app.get("/api/v1/monitors?page=3&per_page=2", headers: headers)
        #expect((last.json["monitors"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["Site 004"])
        let past = try await app.get("/api/v1/monitors?page=4&per_page=2", headers: headers)
        #expect((past.json["monitors"] as? [[String: Any]])?.isEmpty == true)
        #expect((past.json["page"] as? [String: Any])?["number"] as? Int == 4)

        let everything = try await app.get("/api/v1/monitors", headers: headers)
        #expect((everything.json["page"] as? [String: Any])?["per_page"] as? Int == 50)

        for query in ["per_page=0", "per_page=101", "page=0", "page=two"] {
            let refused = try await app.get("/api/v1/monitors?\(query)", headers: headers)
            #expect(refused.status.code == 422, "\(query)")
        }

        let incidents = try await app.get("/api/v1/incidents?state=all&per_page=10", headers: headers)
        #expect((incidents.json["page"] as? [String: Any])?["total"] as? Int == 0)
        await app.shutdown()
    }
}

@Test("A check that changes no status, on a monitor the list doesn't show, doesn't read the list again")
func quietChecksSkipTheList() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, acme) = try await acme(monitors: 30, in: repo)
        let conn = request("/monitors", as: ada, in: acme.id, repo: repo)
        let list = MonitorsLive()
        let empty = MonitorsLive.State(organizationId: acme.id)

        let elsewhere = try await list.handleInfo(MonitorEvent(monitor: UUID(), statusChanged: false), state: empty, conn: conn)
        #expect(elsewhere.board.rows.isEmpty)
        let changed = try await list.handleInfo(MonitorEvent(monitor: UUID(), statusChanged: true), state: empty, conn: conn)
        #expect(changed.board.rows.count == 25)
        let shown = try #require(changed.board.rows.first?.monitor.id)
        #expect(MonitorsLive.shows(shown, changed))
        #expect(!MonitorsLive.shows(UUID(), changed))
    }
}
