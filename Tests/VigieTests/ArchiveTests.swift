import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

private func incident(of monitor: Monitor, ended: Bool, closed: Bool = false, in repo: any Repo) async throws -> Incident {
    var incident = Incident()
    incident.monitorId = monitor.id
    incident.startedAt = .now.addingTimeInterval(-600)
    incident.endedAt = ended ? .now.addingTimeInterval(-60) : nil
    incident.closedAt = closed ? .now : nil
    incident.cause = closed ? "A bad deploy" : nil
    return try await repo.insert(incident)
}

@Test("An archived monitor leaves the list; its page and incidents stay")
func archivedMonitorsLeaveTheList() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let shop = try await makeMonitor("Shop", for: rex, in: repo)
        let blog = try await makeMonitor("Blog", for: rex, in: repo)
        let outage = try await incident(of: shop, ended: true, closed: true, in: repo)
        let context = try await monitors(of: rex, in: repo)

        try await context.archive(shop.id, reason: "The shop closed")
        #expect(try await context.list().map(\.id) == [blog.id])
        #expect(try await context.archived().map(\.id) == [shop.id])
        #expect(try await context.get(shop.id).isArchived)
        #expect(try await repo.get(Incident.self, id: outage.id) != nil)
        let error = await #expect(throws: ValidationErrors.self) { try await context.archive(shop.id, reason: "Again") }
        #expect(messages(error) == ["This monitor is already archived"])
    }
}

@Test("Vigie no longer checks an archived monitor: no check, no ping, no certificate read")
func archivedMonitorsAreNotChecked() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("cron@vigie.test", in: repo)
        let context = try await monitors(of: owner, in: repo)
        let site = try await context.create(FormValues(["name": "Site", "kind": "http", "url": "https://127.0.0.1:9"]).decode(Monitor.editable))
        var heartbeat = Monitor()
        heartbeat.organizationId = site.organizationId
        heartbeat.name = "Backups"
        heartbeat.url = ""
        heartbeat.kind = "heartbeat"
        heartbeat.periodMinutes = 60
        heartbeat.pingToken = "silent"
        // Silent for 2 hours: past its deadline.
        heartbeat.lastStatus = "up"
        heartbeat.lastCheckedAt = .now.addingTimeInterval(-2 * 3600)
        let backups = try await repo.insert(heartbeat)
        try await context.archive(site.id, reason: "Moved")
        try await context.archive(backups.id, reason: "Backups stopped")

        #expect(try await UptimeContext(repo: repo, mailer: TestDelivery()).certificatesDue(at: .now).isEmpty)
        let app = try await TestApp(Vigie.self, repository: repo)
        try await app.jobs.triggerScheduled(CheckAllMonitorsJob.self)
        #expect(try await repo.query(Check.self).all().isEmpty)
        #expect(try await repo.query(Incident.self).all().isEmpty)
        #expect(await app.mailbox.sentEmails.isEmpty)
        #expect(try await app.get("/ping/silent").status == .notFound)
        #expect(try await repo.get(Monitor.self, id: backups.id)?.lastStatus == "up")
        await app.shutdown()
    }
}

@Test("Archiving needs a reason, which the audit log keeps")
func archiveIsAudited() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let shop = try await makeMonitor("Shop", for: rex, in: repo)
        let context = try await monitors(of: rex, in: repo)
        let error = await #expect(throws: ValidationErrors.self) { try await context.archive(shop.id, reason: "  ") }
        #expect(error?.fieldErrors["reason"] == ["Give a reason"])
        #expect(try await !context.get(shop.id).isArchived)

        try await context.archive(shop.id, reason: " The shop closed ")
        let event = try #require(try await AuditLog.events(of: shop.organizationId, in: repo).first)
        #expect(event.action == "monitor.archived")
        #expect(event.subjectId == shop.id.uuidString)
        #expect(event.actorEmail == "rex@vigie.test")
        #expect(event.reason == "The shop closed")
        #expect(event.details == #"{"name":"Shop"}"#)
    }
}

@Test("A monitor waits for its incidents to be closed, recovered or not, before it's archived")
func archiveWaitsForClosure() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let context = try await monitors(of: rex, in: repo)
        for ended in [false, true] {
            let site = try await makeMonitor(ended ? "Recovered" : "Down", for: rex, in: repo)
            _ = try await incident(of: site, ended: ended, in: repo)
            let error = await #expect(throws: ValidationErrors.self) { try await context.archive(site.id, reason: "Retired") }
            #expect(messages(error) == ["Close its incident first"])
            #expect(try await !context.get(site.id).isArchived)
        }
        let closed = try await makeMonitor("Closed", for: rex, in: repo)
        _ = try await incident(of: closed, ended: false, closed: true, in: repo)
        try await context.archive(closed.id, reason: "Shut down for good")
        #expect(try await context.get(closed.id).isArchived)
    }
}

@Test("An archived monitor doesn't change")
func archivedMonitorsDontChange() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let shop = try await makeMonitor("Shop", for: rex, in: repo)
        let context = try await monitors(of: rex, in: repo)
        try await context.archive(shop.id, reason: "The shop closed")
        let changes = try FormValues(["name": "Shop v2", "kind": "http", "url": shop.url]).decode(Monitor.editable)
        let error = await #expect(throws: ValidationErrors.self) { try await context.update(shop.id, with: changes) }
        #expect(messages(error) == ["An archived monitor doesn't change"])
    }
}

@Test("The database refuses to delete a monitor that has incidents")
func monitorsCannotBeDeleted() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let shop = try await makeMonitor("Shop", for: rex, in: repo)
        _ = try await incident(of: shop, ended: true, in: repo)
        // Last: the refused statement aborts the test's transaction.
        await #expect(throws: (any Error).self) {
            try await repo.executeRawSQL("DELETE FROM monitors WHERE id = '\(shop.id.uuidString)'")
        }
    }
}

@Test("From the list or the monitor's page, archiving asks for a reason and shows who archived it")
func archivingFromThePages() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let blog = try await makeMonitor("Blog", for: ada, in: repo)
        _ = try await incident(of: blog, ended: false, in: repo)

        // An observer gets no archive modal.
        let observer = try await connect(MonitorsLive(), at: "/monitors?archive=\(shop.id)", as: olive, in: acme.id, repo: repo)
        #expect(await !observer.html.contains(#"id="monitors-modal""#))

        let list = try await connect(MonitorsLive(), at: "/monitors?archive=\(shop.id)", as: ada, in: acme.id, repo: repo)
        #expect(await list.html.contains("Archive Shop?"))
        let blank = try await list.handle(LiveEvent(name: "archive", values: ["reason": [""]]))
        #expect(blank.navigation == nil)
        #expect(await list.html.contains("Give a reason"))
        let done = try await list.handle(LiveEvent(name: "archive", values: ["reason": ["The shop closed"]]))
        #expect(done.navigation == LiveNavigation(kind: .patch, url: "/monitors"))
        // Shop leaves the list for the archived page, which a link under the list opens.
        let html = await list.html
        #expect(html.contains(#"<a href="/monitors/archived">"#))
        #expect(html.contains("1 archived monitor</a>"))
        #expect(!html.contains(#"aria-label="Archive Shop""#))
        #expect(html.contains(#"aria-label="Archive Blog""#))

        // Its page says who archived it and why, without Edit or Archive.
        let page = try await connect(
            MonitorLive(), at: "/monitors/\(shop.id)", as: ada, in: acme.id, repo: repo, parameters: ["id": shop.id.uuidString]
        )
        #expect(await page.html.contains("by ada@vigie.test.</strong> The shop closed Vigie no longer checks it."))
        #expect(await !page.html.contains("?archive"))

        // From Blog's page, its open incident refuses, in the modal.
        let blogs = try await connect(
            MonitorLive(), at: "/monitors/\(blog.id)?archive", as: ada, in: acme.id, repo: repo, parameters: ["id": blog.id.uuidString]
        )
        #expect(await blogs.html.contains("Archive Blog?"))
        _ = try await blogs.handle(LiveEvent(name: "archive", values: ["reason": ["Retired"]]))
        #expect(await blogs.html.contains("Close its incident first"))
        #expect(try await repo.get(Monitor.self, id: blog.id)?.isArchived == false)
    }
}
