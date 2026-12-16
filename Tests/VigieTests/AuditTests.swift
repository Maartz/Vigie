import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// An organization's audit trail, oldest first.
private func trail(of organization: UUID, in repo: any Repo) async throws -> [AuditEvent] {
    try await repo.query(AuditEvent.self).where { $0.organizationId == organization }.orderBy(\.id, .asc).all()
}

private func details(_ event: AuditEvent) throws -> [String: String] {
    try JSONDecoder().decode([String: String].self, from: Data(event.details.utf8))
}

@Test("Signing up records the new organization, signed by its first admin")
func signupIsAudited() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, _) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let acme = try #require(try await OrganizationsContext(repo: repo).organizations(of: ada.id).first)
        let events = try await trail(of: acme.id, in: repo)
        #expect(events.map(\.action) == ["organization.created"])
        let event = try #require(events.first)
        #expect(event.actorId == ada.id)
        #expect(event.actorEmail == "ada@vigie.test")
        #expect(event.subjectType == "organization")
        #expect(event.subjectId == acme.id.uuidString)
        #expect(try details(event) == ["name": "Acme"])
        #expect(event.reason == nil)
    }
}

@Test("Creating and changing a monitor is recorded with what changed; a refused change leaves no trace")
func monitorChangesAreAudited() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, _) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let context = try await monitors(of: ada, in: repo)
        func changes(_ values: [String: String]) throws -> Changes<Monitor> {
            try FormValues(["kind": "http", "url": "https://shop.example"].merging(values) { $1 }).decode(Monitor.editable)
        }
        let shop = try await context.create(changes(["name": "Shop"]))
        _ = try await context.update(shop.id, with: changes(["name": "Shop v2"]))
        // Saving without a change writes nothing.
        _ = try await context.update(shop.id, with: changes(["name": "Shop v2"]))
        // A webhook URL holds a secret: the trail says it changed, never what it is.
        _ = try await context.update(shop.id, with: changes(["name": "Shop v2", "webhookUrl": "https://hooks.slack.com/services/T0/B0/secret"]))
        let blank = try changes(["name": ""])
        await #expect(throws: ValidationErrors.self) { _ = try await context.update(shop.id, with: blank) }

        let events = try await trail(of: context.organizationId, in: repo)
        #expect(events.map(\.action) == ["organization.created", "monitor.created", "monitor.updated", "monitor.updated"])
        let created = try #require(events.dropFirst().first)
        #expect(created.subjectType == "monitor")
        #expect(created.subjectId == shop.id.uuidString)
        #expect(created.actorId == ada.id)
        #expect(created.actorEmail == "ada@vigie.test")
        #expect(try details(created)["name"] == "Shop")
        #expect(try details(created)["url"] == "https://shop.example")
        #expect(try details(events[2]) == ["name": "Shop → Shop v2"])
        #expect(try details(events[3]) == ["webhookUrl": "changed"])
        #expect(!events.contains { $0.details.contains("hooks.slack.com") })
    }
}

@Test("The trail is append-only: the database refuses to change or delete an event")
func auditIsAppendOnly() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, _) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let acme = try #require(try await OrganizationsContext(repo: repo).organizations(of: ada.id).first)
        for sql in [#"UPDATE "audit_events" SET "action" = 'forged'"#, #"DELETE FROM "audit_events""#, #"TRUNCATE "audit_events""#] {
            // Each attempt runs in its own savepoint, so that a refusal doesn't end the test's transaction.
            let error = await #expect(throws: (any Error).self, "\(sql)") {
                try await repo.transaction { transaction in try await transaction.executeRawSQL(sql) }
            }
            #expect(String(reflecting: error).contains("audit_events is append-only"), "\(sql)")
        }
        #expect(try await trail(of: acme.id, in: repo).map(\.action) == ["organization.created"])
    }
}

@Test("Admins and observers read their organization's trail; responders don't see it")
func auditPageRights() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let accounts = AccountsContext(repo: repo)
        let (ada, adaToken) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
        let acme = try #require(try await OrganizationsContext(repo: repo).organizations(of: ada.id).first)
        let (olive, oliveToken) = try await accounts.register(email: "olive@vigie.test", password: "a-long-password", organization: "Olive Labs")
        let (rex, rexToken) = try await accounts.register(email: "rex@vigie.test", password: "a-long-password", organization: "Rex Labs")
        try await addMember(olive, to: acme, role: .observer, in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        _ = try await makeMonitor("Shop", for: ada, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)

        /// Signs in, works in Acme, and returns the organization page and the audit tab.
        func pages(_ user: User, _ token: String) async throws -> (organization: TestResponse, audit: TestResponse) {
            let browser = app.browser()
            await browser.signIn(user, token: token)
            _ = try await browser.post("/organizations/\(acme.id)/current", form: ["_csrf_token": csrf(browser.get("/monitors"))])
            // The log moved under the organization; the old address follows it.
            #expect(try await browser.get("/audit").header(.location) == "/organization/audit")
            return try await (browser.get("/organization"), browser.get("/organization/audit"))
        }

        let admin = try await pages(ada, adaToken)
        #expect(admin.audit.status.code == 200)
        #expect(admin.organization.text.contains(#"href="/organization/audit""#))
        #expect(admin.audit.text.contains(#"<a href="/organization/audit" aria-current="page""#))
        // Newest first: the monitor, then the organization.
        let text = admin.audit.text
        let monitor = try #require(text.range(of: "monitor.created"))
        let organization = try #require(text.range(of: "organization.created"))
        #expect(monitor.lowerBound < organization.lowerBound)
        #expect(text.contains("ada@vigie.test"))
        #expect(!text.contains("Olive Labs"))

        let observer = try await pages(olive, oliveToken)
        #expect(observer.audit.status.code == 200)
        #expect(observer.organization.text.contains(#"href="/organization/audit""#))
        // An observer has no API tokens tab.
        #expect(!observer.audit.text.contains(#"href="/organization/tokens""#))

        let responder = try await pages(rex, rexToken)
        #expect(responder.audit.status.code == 403)
        #expect(!responder.organization.text.contains(#"href="/organization/audit""#))
        await app.shutdown()
    }
}

@Test("The audit log follows the organization's changes, and closes for a reader who loses it")
func auditLogIsLive() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        let olives = try await addMember(olive, to: acme, role: .observer, in: repo).id
        let page = AuditLive()
        let conn = request("/organization/audit", as: olive, in: acme.id, repo: repo)
        let state = try await page.mount(conn, context: LiveContext())
        #expect(!page.render(state).html.contains("monitor.created"))

        _ = try await makeMonitor("Shop", for: ada, in: repo)
        let followed = try await page.handleInfo(.changed, state: state, conn: conn)
        #expect(page.render(followed).html.contains("monitor.created"))

        let admin = try await OrganizationsContext(member: #require(Member.of(ada, in: acme.id, repo: repo)), repo: repo)
        try await admin.changeRole(olives, to: .responder, external: false, reason: "On call now")
        let closed = try await page.handleInfo(.changed, state: followed, conn: conn)
        #expect(page.render(closed).html.contains("Access removed"))
    }
}
