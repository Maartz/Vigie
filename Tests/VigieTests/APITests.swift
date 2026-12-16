import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Acme: Ada administers it, Rex responds. Shop is down with an open incident, Blog is up,
/// Old is archived. Globex, next door, has its own monitor.
private struct Acme {
    let ada: User
    let rex: User
    let acme: Organization
    let shop: Monitor
    let blog: Monitor
    let foreign: Monitor
    let incident: UUID
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        acme = try await makeOrganization("Acme", admin: ada, in: repo)
        rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        let monitor = try await makeMonitor("Shop", for: ada, in: repo)
        shop = monitor
        try await uptime.record("up", latency: 30, for: monitor)
        let monitorId = monitor.id
        try await uptime.record("down", for: #require(try await repo.get(Monitor.self, id: monitorId)))
        incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first()).id
        blog = try await makeMonitor("Blog", for: ada, in: repo)
        try await uptime.record("up", latency: 80, for: blog)
        let old = try await makeMonitor("Old", for: ada, in: repo)
        try await monitors(of: ada, in: repo).archive(old.id, reason: "Retired")

        let gus = try await makeUser("gus@vigie.test", in: repo)
        _ = try await makeOrganization("Globex", admin: gus, in: repo)
        foreign = try await makeMonitor("Globex site", for: gus, in: repo)
    }

    func tokens(_ user: User) async throws -> OrganizationsContext {
        try await OrganizationsContext(member: #require(Member.of(user, in: acme.id, repo: repo)), repo: repo)
    }

    func secret(_ name: String = "Deploy", access: ApiToken.Access = .read) async throws -> String {
        try await tokens(ada).createToken(name: name, access: access).secret
    }
}

private func bearer(_ secret: String) -> [String: String] {
    ["Authorization": "Bearer \(secret)"]
}

@Test("Admins create and revoke tokens, each change audited; the secret shows once and the table keeps its hash")
func tokensAreAdminsOnly() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let admin = try await acme.tokens(acme.ada)
        let (token, secret) = try await admin.createToken(name: "  Deploy script ", access: .write)
        #expect(secret.hasPrefix("vig_") && secret.count > 40)
        #expect(token.name == "Deploy script")
        #expect(token.prefix == String(secret.prefix(12)))
        let stored = try #require(try await repo.get(ApiToken.self, id: token.id))
        #expect(stored.tokenHash == Auth.sha256Hex(secret))
        #expect(stored.tokenHash != secret)

        let blank = await #expect(throws: ValidationErrors.self) { try await admin.createToken(name: " ", access: .read) }
        #expect(messages(blank) == ["Name the token after what uses it"])

        let rex = try await acme.tokens(acme.rex)
        await #expect(throws: NexusHTTPError.self) { try await rex.createToken(name: "Mine", access: .write) }
        await #expect(throws: NexusHTTPError.self) { try await rex.tokens() }

        try await admin.revokeToken(token.id)
        #expect(try await admin.tokens().isEmpty)
        await #expect(throws: NexusHTTPError.self) { try await admin.revokeToken(token.id) }
        let actions = try await AuditLog.events(of: acme.acme.id, in: repo).map(\.action)
        #expect(actions.prefix(2) == ["api_token.revoked", "api_token.created"])

        for index in 1...20 {
            _ = try await admin.createToken(name: "Script \(index)", access: .read)
        }
        let full = await #expect(throws: ValidationErrors.self) { try await admin.createToken(name: "One more", access: .read) }
        #expect(messages(full) == ["An organization has 20 tokens at most: revoke one first"])
    }
}

@Test("A token reads its organization's monitors and incidents as JSON, and nothing of another's")
func readingTheAPI() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let secret = try await acme.secret()
        let rex = try await acme.tokens(acme.rex).actor
        try await IncidentsContext(member: rex, repo: repo).publish(acme.incident, stage: .identified, message: "The payment provider is down.")
        let app = try await TestApp(Vigie.self, repository: repo)

        let list = try await app.get("/api/v1/monitors", headers: bearer(secret))
        #expect(list.status.code == 200)
        #expect(list.header("Content-Type") == "application/json")
        let monitors = try #require(list.json["monitors"] as? [[String: Any]])
        #expect(monitors.compactMap { $0["name"] as? String } == ["Shop", "Blog"])
        #expect(monitors.first?["status"] as? String == "down")
        #expect(monitors.last?["latency_ms"] as? Int == 80)
        #expect(monitors.last?["failure"] is NSNull)
        #expect(list.header("X-RateLimit-Limit") == "60")

        let shop = try await app.get("/api/v1/monitors/\(acme.shop.id)", headers: bearer(secret))
        #expect(shop.json["open_incident_id"] as? String == acme.incident.uuidString.lowercased() || shop.json["open_incident_id"] as? String == acme.incident.uuidString)
        #expect(shop.json["uptime_24h"] as? Double == 50)
        // An empty value is null, never a missing key.
        let blog = try await app.get("/api/v1/monitors/\(acme.blog.id)", headers: bearer(secret))
        #expect(blog.json["open_incident_id"] is NSNull)
        #expect((blog.json["monitor"] as? [String: Any])?["period_minutes"] is NSNull)

        let foreign = try await app.get("/api/v1/monitors/\(acme.foreign.id)", headers: bearer(secret))
        #expect(foreign.status.code == 404)
        #expect(foreign.json["error"] as? String == "No monitor here")

        let open = try await app.get("/api/v1/incidents", headers: bearer(secret))
        let incidents = try #require(open.json["incidents"] as? [[String: Any]])
        #expect(incidents.count == 1)
        #expect(incidents.first?["monitor_name"] as? String == "Shop")
        #expect(incidents.first?["public_stage"] as? String == "identified")
        #expect(incidents.first?["closed_at"] is NSNull)
        #expect(try await app.get("/api/v1/incidents?state=late", headers: bearer(secret)).status.code == 422)

        let detail = try await app.get("/api/v1/incidents/\(acme.incident)", headers: bearer(secret))
        let updates = try #require(detail.json["updates"] as? [[String: Any]])
        #expect(updates.first?["message"] as? String == "The payment provider is down.")

        let hash = Auth.sha256Hex(secret)
        #expect(try await repo.query(ApiToken.self).where { $0.tokenHash == hash }.first()?.lastUsedAt != nil)
    }
}

@Test("Without a token that works, the API answers 401 in JSON; a browser's session doesn't count")
func refusedWithoutToken() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let app = try await TestApp(Vigie.self, repository: repo)

        let none = try await app.get("/api/v1/monitors")
        #expect(none.status.code == 401)
        #expect(none.header("WWW-Authenticate") == #"Bearer realm="Vigie""#)
        #expect(none.json["error"] as? String == "Send a token: Authorization: Bearer vig_…")
        let wrong = try await app.get("/api/v1/monitors", headers: bearer("vig_nope"))
        #expect(wrong.header("WWW-Authenticate") == #"Bearer realm="Vigie", error="invalid_token""#)

        // Logged in, but no token: still 401.
        let (ada, adaToken) = try await AccountsContext(repo: repo).register(email: "bea@vigie.test", password: "a-long-password", organization: "Bea Labs")
        let browser = app.browser()
        await browser.signIn(ada, token: adaToken)
        #expect(try await browser.get("/api/v1/monitors").status.code == 401)

        // A revoked token stops at once, and so does one whose admin isn't one anymore.
        let revoked = try await acme.tokens(acme.ada).createToken(name: "Old", access: .read)
        try await acme.tokens(acme.ada).revokeToken(revoked.token.id)
        #expect(try await app.get("/api/v1/monitors", headers: bearer(revoked.secret)).status.code == 401)
        let secret = try await acme.secret()
        #expect(try await app.get("/api/v1/monitors", headers: bearer(secret)).status.code == 200)
        let adaId = acme.ada.id
        let organizationId = acme.acme.id
        let membership = try #require(try await repo.query(Membership.self).where { $0.userId == adaId && $0.organizationId == organizationId }.first())
        _ = try await repo.update(Membership.self, id: membership.id, Changes<Membership>().setting(\.role, to: .responder))
        #expect(try await app.get("/api/v1/monitors", headers: bearer(secret)).status.code == 401)

        // An unknown API path is a JSON 404, even from curl's Accept: */*.
        let lost = try await app.get("/api/v1/nope", headers: ["Accept": "*/*"])
        #expect(lost.status.code == 404)
        #expect(lost.header("Content-Type") == "application/json")
    }
}

@Test("A write token schedules and ends a maintenance window, audited as the token; a read token can't")
func writingMaintenance() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let app = try await TestApp(Vigie.self, repository: repo)
        let path = "/api/v1/monitors/\(acme.blog.id)/maintenance"

        let reader = try await acme.secret("Dashboard", access: .read)
        let refused = try await app.post(path, json: ["minutes": "30"], headers: bearer(reader))
        #expect(refused.status.code == 403)
        #expect(refused.json["error"] as? String == "This token only reads: create a read and write token")

        let writer = try await acme.secret("Deploy", access: .write)
        struct Body: Encodable, Sendable {
            let minutes: Int
            let reason: String
        }
        let invalid = try await app.post(path, json: Body(minutes: 7, reason: ""), headers: bearer(writer))
        #expect(invalid.status.code == 422)
        let fields = try #require(invalid.json["fields"] as? [String: [String]])
        #expect(fields["minutes"] == ["Choose a duration"])
        #expect(fields["reason"] == ["Give the reason"])

        // No CSRF token, no cookie: the API doesn't need them.
        let created = try await app.post(path, json: Body(minutes: 30, reason: "Deploy 1.4"), headers: bearer(writer))
        #expect(created.status.code == 201)
        #expect(created.json["state"] as? String == "running")
        let id = try #require(created.json["id"] as? String)
        let blogId = acme.blog.id
        #expect(try await MaintenanceContext.active(for: blogId, in: repo) != nil)
        let event = try #require(try await AuditLog.events(of: acme.acme.id, in: repo).first)
        #expect(event.action == "maintenance.scheduled")
        #expect(event.actorEmail == "ada@vigie.test via API token “Deploy”")

        let shown = try await app.get("/api/v1/monitors/\(acme.blog.id)", headers: bearer(reader))
        #expect((shown.json["maintenance"] as? [[String: Any]])?.count == 1)

        #expect(try await app.delete("/api/v1/maintenance/\(id)", headers: bearer(reader)).status.code == 403)
        let ended = try await app.delete("/api/v1/maintenance/\(id)", headers: bearer(writer))
        #expect(ended.status.code == 204)
        #expect(try await MaintenanceContext.active(for: blogId, in: repo) == nil)
        #expect(try await app.delete("/api/v1/maintenance/\(id)", headers: bearer(writer)).status.code == 422)

        // A browser's form still needs its CSRF token.
        let (bea, beaToken) = try await AccountsContext(repo: repo).register(email: "bea@vigie.test", password: "a-long-password", organization: "Bea Labs")
        let browser = app.browser()
        await browser.signIn(bea, token: beaToken)
        #expect(try await browser.post("/organizations", form: ["name": "Sneaky"]).status.code == 403)
    }
}

@Test("A token makes 60 requests a minute; the next one gets a 429 in JSON")
func rateLimited() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let secret = try await acme.secret()
        let other = try await acme.secret("Other")
        let app = try await TestApp(Vigie.self, repository: repo)
        for _ in 1...60 {
            let response = try await app.get("/api/v1/incidents", headers: bearer(secret))
            try #require(response.status.code == 200)
        }
        let limited = try await app.get("/api/v1/incidents", headers: bearer(secret))
        #expect(limited.status.code == 429)
        #expect(limited.header("Retry-After") != nil)
        #expect(limited.json["error"] as? String == "Slow down: a token makes 60 requests a minute at most")
        // Each token counts on its own.
        #expect(try await app.get("/api/v1/incidents", headers: bearer(other)).status.code == 200)
    }
}

@Test("The organization page lists the tokens for admins, shows a new secret once, and revokes")
func tokensOnTheOrganizationPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let rexPage = try await connect(OrganizationLive(), at: "/organization", as: acme.rex, in: acme.acme.id, repo: repo)
        #expect(await !rexPage.html.contains("API tokens"))

        let page = try await connect(OrganizationLive(), at: "/organization/tokens?token", as: acme.ada, in: acme.acme.id, repo: repo)
        #expect(await page.html.contains("New API token"))
        _ = try await page.handle(LiveEvent(name: "create-token", values: ["name": [""], "access": ["write"]]))
        #expect(await page.html.contains("Name the token after what uses it"))
        _ = try await page.handle(LiveEvent(name: "create-token", values: ["name": ["Deploy"], "access": ["write"]]))
        let html = await page.html
        #expect(html.contains("Token “Deploy” created"))
        // The TokenSecret hook copies it, and warns once before the modal closes without a copy.
        #expect(html.contains(#"esw-hook="TokenSecret""#))
        #expect(html.contains(#"class="btn copy-secret""#))
        #expect(html.contains(#/id="token-secret"[^>]*esw-ignore/#))
        #expect(html.contains(#/class="secret-warning"[^>]*hidden/#))
        let secret = try #require(html.firstMatch(of: #/vig_[A-Za-z0-9_-]{30,}/#)).0
        #expect(try await OrganizationsContext.authenticate(String(secret), repo: repo)?.token.access == .write)
        #expect(html.contains("Read and write"))
        #expect(html.contains("Never used"))

        let token = try #require(try await acme.tokens(acme.ada).tokens().first?.token)
        let revoking = try await connect(OrganizationLive(), at: "/organization/tokens?revoke-token=\(token.id)", as: acme.ada, in: acme.acme.id, repo: repo)
        #expect(await revoking.html.contains("Revoke the token “Deploy”?"))
        _ = try await revoking.handle(LiveEvent(name: "revoke-token", values: [:]))
        #expect(await revoking.html.contains("The token “Deploy” no longer works."))
        #expect(try await OrganizationsContext.authenticate(String(secret), repo: repo) == nil)
    }
}
