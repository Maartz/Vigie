import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("Registering creates the account's organization, with the account as its admin")
func signupCreatesItsOrganization() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (user, _) = try await AccountsContext(repo: repo).register(email: "ada@vigie.test", password: "a-long-password", organization: "  Acme ")
        let membership = try #require(try await repo.query(Membership.self).where { $0.userId == user.id }.first())
        #expect(membership.role == .admin)
        #expect(membership.isActive)
        #expect(membership.invitedBy == nil)
        #expect(!membership.external)
        #expect(try await repo.get(Organization.self, id: membership.organizationId)?.name == "Acme")
    }
}

@Test("Registering needs an organization name")
func signupNeedsAnOrganizationName() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        do {
            _ = try await AccountsContext(repo: repo).register(email: "ada@vigie.test", password: "a-long-password", organization: "   ")
            Issue.record("registered without an organization")
        } catch let errors as ValidationErrors {
            #expect(errors["organization"] == ["Enter your organization's name"])
        }
        #expect(try await repo.query(User.self).where { $0.email == "ada@vigie.test" }.first() == nil)
    }
}

@Test("A monitor belongs to its organization: another one neither lists nor reads it")
func monitorsBelongToTheirOrganization() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let globex = try await makeOrganization("Globex", admin: makeUser("bob@vigie.test", in: repo), in: repo)
        let changes = try FormValues(["name": "Shop", "kind": "http", "url": "https://shop.example"]).decode(Monitor.editable)
        let shop = try await monitors(of: ada, in: repo).create(changes)
        #expect(shop.organizationId == acme.id)

        let theirs = MonitorsContext(repo: repo, organizationId: globex.id)
        #expect(try await theirs.list().isEmpty)
        await #expect(throws: SpectroError.self) { try await theirs.get(shop.id) }
    }
}

@Test("A status change mails the organization's active responders, and no one else")
func alertsGoToActiveResponders() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let mailer = TestDelivery()
        let admin = try await makeUser("admin@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: admin, in: repo)
        try await addMember(makeUser("rex@vigie.test", in: repo), to: acme, role: .responder, in: repo)
        try await addMember(makeUser("vendor@vigie.test", in: repo), to: acme, role: .responder, external: true, in: repo)
        try await addMember(makeUser("audit@vigie.test", in: repo), to: acme, role: .observer, in: repo)
        var gone = try await addMember(makeUser("gone@vigie.test", in: repo), to: acme, role: .responder, in: repo)
        gone = try await repo.update(Membership.self, id: gone.id, Changes<Membership>().setting(\.deactivatedAt, to: .now))
        #expect(!gone.isActive)

        let changes = try FormValues(["name": "Shop", "kind": "http", "url": "http://127.0.0.1:9"]).decode(Monitor.editable)
        let shop = try await monitors(of: admin, in: repo).create(changes)
        let uptime = UptimeContext(repo: repo, mailer: mailer)
        try await uptime.record("up", latency: 42, for: shop)
        try await uptime.record("down", for: shop)

        #expect(await mailer.sentEmails.map(\.to).sorted() == ["rex@vigie.test", "vendor@vigie.test"])
        #expect(await mailer.sentEmails.allSatisfy { $0.subject == "Shop is down" })
    }
}

@Test("Signing in works in the user's organization, kept in the session for every page")
func sessionKeepsTheOrganization() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let ada = app.browser()
        let form = try await ada.get("/auth/register")
        _ = try await ada.post("/auth/register", form: [
            "name": "Test person", "email": "ada@vigie.test", "password": "a-long-password", "organization": "Acme", "_csrf_token": csrf(form),
        ])
        let owner = try #require(try await repo.query(User.self).where { $0.email == "ada@vigie.test" }.first())
        let acme = try await organization(of: owner, in: repo)
        let changes = try FormValues(["name": "Shop", "kind": "http", "url": "https://shop.example"]).decode(Monitor.editable)
        _ = try await monitors(of: owner, in: repo).create(changes)

        let list = try await ada.get("/monitors")
        #expect(list.status.code == 200)
        #expect(list.text.contains("Shop"))
        #expect(list.text.contains("/status/\(acme)"))
        await app.shutdown()
    }
}
