import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("An instance's first account registers freely; after it, only someone invited, unless registration is open")
func registrationClosesAfterFirstAccount() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        try await Registration.$openOverride.withValue(false) {
            let accounts = AccountsContext(repo: repo)
            #expect(try await accounts.registrationOpen())
            let (ada, _) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
            #expect(try await !accounts.registrationOpen())

            let refused = await #expect(throws: ValidationErrors.self) {
                _ = try await accounts.register(email: "eve@vigie.test", password: "a-long-password", organization: "Evil")
            }
            #expect(refused?.modelErrors == [Registration.inviteOnlyMessage])
            #expect(try await repo.query(Organization.self).all().count == 1)

            // An invitation still lets someone in.
            let acme = try #require(try await repo.query(Organization.self).first())
            let admin = try #require(try await Member.of(ada, in: acme.id, repo: repo))
            let (_, token) = try await OrganizationsContext(repo: repo, mailer: TestDelivery())
                .invite(email: "rex@vigie.test", role: .responder, external: false, by: admin)
            _ = try await accounts.register(email: "rex@vigie.test", password: "a-long-password", invitation: token)

            // The page says so instead of showing its form, and a post is refused.
            let app = try await TestApp(Vigie.self, repository: repo)
            let browser = app.browser()
            let page = try await browser.get("/auth/register")
            #expect(page.text.contains("Invite-only"))
            #expect(!page.text.contains(#"name="organization""#))
            let login = try await browser.get("/auth/login")
            let posted = try await browser.post("/auth/register", form: [
                "name": "Eve", "email": "eve@vigie.test", "password": "a-long-password", "organization": "Evil", "_csrf_token": csrf(login),
            ])
            #expect(posted.status == .forbidden)
            await app.shutdown()
        }
        try await Registration.$openOverride.withValue(true) {
            _ = try await AccountsContext(repo: repo).register(email: "sam@vigie.test", password: "a-long-password", organization: "Other")
        }
    }
}

@Test("VIGIE_OPEN_REGISTRATION opens registration")
func openRegistrationSetting() {
    #expect(Registration.isOpen(environment: ["VIGIE_OPEN_REGISTRATION": "true"]))
    #expect(Registration.isOpen(environment: ["VIGIE_OPEN_REGISTRATION": "1"]))
    #expect(!Registration.isOpen(environment: ["VIGIE_OPEN_REGISTRATION": "false"]))
}
