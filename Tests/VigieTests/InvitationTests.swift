import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// Ada administers Acme; `mailer` keeps what the invitations send.
private struct Acme {
    let ada: User
    let organization: Organization
    let admin: Member
    let mailer = TestDelivery()
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        ada = try await makeUser("ada@vigie.test", in: repo)
        organization = try await makeOrganization("Acme", admin: ada, in: repo)
        admin = try await #require(Member.of(ada, in: organization.id, repo: repo))
    }

    var invitations: OrganizationsContext {
        OrganizationsContext(repo: repo, mailer: mailer)
    }

    @discardableResult
    func invite(_ email: String, as role: Membership.Role = .responder, external: Bool = false) async throws -> String {
        try await invitations.invite(email: email, role: role, external: external, by: admin).token
    }

    func trail() async throws -> [AuditEvent] {
        try await repo.query(AuditEvent.self).where { $0.organizationId == organization.id }.orderBy(\.id, .asc).all()
    }
}

private func details(_ event: AuditEvent?) throws -> [String: String] {
    try JSONDecoder().decode([String: String].self, from: Data(#require(event).details.utf8))
}

@Test("Inviting mails the link; the database keeps only the token's hash")
func invitingSendsAMail() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let token = try await acme.invite(" Alice@Example.com ")

        let sent = await acme.mailer.sentEmails
        #expect(sent.map(\.to) == ["alice@example.com"])
        #expect(sent.first?.subject == "ada@vigie.test invited you to Acme on Vigie")
        #expect(sent.first?.body.contains("/invitations/\(token)\n") == true)
        #expect(sent.first?.body.hasPrefix("ada@vigie.test invited you to join Acme on Vigie, as a responder.") == true)

        let invitation = try #require(try await repo.query(Invitation.self).first())
        #expect(invitation.email == "alice@example.com")
        #expect(invitation.tokenHash == Auth.sha256Hex(token))
        #expect(invitation.tokenHash != token)
        #expect(abs(invitation.expiresAt.timeIntervalSinceNow - 7 * 24 * 3600) < 60)

        let invited = try await acme.trail().last
        #expect(invited?.action == "member.invited")
        #expect(invited?.subjectType == "invitation")
        #expect(try details(invited) == ["email": "alice@example.com", "role": "responder"])
    }
}

@Test("An invitation is accepted only by the account of its email")
func invitationIsBoundToItsEmail() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let token = try await acme.invite(" Alice@Example.com ", as: .observer, external: true)
        let alice = try await makeUser("alice@example.com", in: repo)
        let bob = try await makeUser("bob@example.com", in: repo)

        let error = await #expect(throws: ValidationErrors.self) { try await acme.invitations.accept(token: token, as: bob) }
        #expect(messages(error) == ["This invitation is for another email"])
        #expect(try await Member.of(bob, in: acme.organization.id, repo: repo) == nil)

        let membership = try await acme.invitations.accept(token: token, as: alice)
        #expect(membership.role == .observer)
        #expect(membership.external)
        #expect(membership.invitedBy == acme.ada.id)
        #expect(try await Member.of(alice, in: acme.organization.id, repo: repo)?.role == .observer)

        let accepted = try await acme.trail().last
        #expect(accepted?.action == "invitation.accepted")
        #expect(accepted?.actorEmail == "alice@example.com")
        #expect(accepted?.subjectId == membership.id.uuidString)
        #expect(try details(accepted) == ["member": "alice@example.com", "role": "observer", "external": "yes"])
    }
}

@Test("An expired, accepted or revoked invitation no longer works")
func staleInvitationsAreRefused() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let accepted = try await acme.invite("alice@example.com")
        let expired = try await acme.invite("carol@example.com")
        let revoked = try await acme.invite("dave@example.com")
        let alice = try await makeUser("alice@example.com", in: repo)
        let carol = try await makeUser("carol@example.com", in: repo)
        let dave = try await makeUser("dave@example.com", in: repo)

        try await acme.invitations.accept(token: accepted, as: alice)
        let carols = try #require(try await acme.invitations.invitation(token: expired))
        _ = try await repo.update(Invitation.self, id: carols.id, Changes<Invitation>().setting(\.expiresAt, to: Date.now.addingTimeInterval(-1)))
        let daves = try #require(try await acme.invitations.invitation(token: revoked))
        try await acme.invitations.revokeInvitation(daves.id, by: acme.admin)

        for (token, user) in [(accepted, alice), (expired, carol), (revoked, dave), ("made-up", dave)] {
            #expect(try await acme.invitations.invitation(token: token) == nil)
            let error = await #expect(throws: ValidationErrors.self) { try await acme.invitations.accept(token: token, as: user) }
            #expect(messages(error) == ["This invitation has expired or was already used"])
        }
        #expect(try await Member.of(carol, in: acme.organization.id, repo: repo) == nil)
        #expect(try await Member.of(dave, in: acme.organization.id, repo: repo) == nil)
        let revocation = try await acme.trail().last
        #expect(revocation?.action == "invitation.revoked")
        #expect(try details(revocation) == ["email": "dave@example.com", "role": "responder"])
    }
}

@Test("Inviting again replaces the open invitation: the first link stops working")
func invitingAgainResends() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let first = try await acme.invite("alice@example.com")
        let second = try await acme.invite("alice@example.com", as: .observer)
        #expect(try await acme.invitations.invitation(token: first) == nil)
        #expect(try await acme.invitations.invitation(token: second)?.role == .observer)
        #expect(try await acme.invitations.openInvitations(in: acme.organization.id).count == 1)
        #expect(await acme.mailer.sentEmails.count == 2)
        let resent = try await acme.trail().last
        #expect(try details(resent) == ["email": "alice@example.com", "role": "observer", "resent": "yes"])
    }
}

@Test("A member isn't invited: an active one is already in, a deactivated one is reactivated")
func invitingAMember() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme.organization, role: .responder, in: repo).id
        var error = await #expect(throws: ValidationErrors.self) { try await acme.invite("Rex@vigie.test") }
        #expect(error?.fieldErrors["email"] == ["Already a member"])

        try await OrganizationsContext(member: acme.admin, repo: repo).deactivate(rexs, reason: "Contract ended")
        error = await #expect(throws: ValidationErrors.self) { try await acme.invite("rex@vigie.test") }
        #expect(error?.fieldErrors["email"] == ["Reactivate this member instead"])
        #expect(await acme.mailer.sentEmails.isEmpty)
    }
}

@Test("Only admins invite and revoke")
func onlyAdminsInvite() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme.organization, role: .responder, in: repo)
        let responder = try await #require(Member.of(rex, in: acme.organization.id, repo: repo))
        let invitation = try await acme.invitations.invite(email: "alice@example.com", role: .responder, external: false, by: acme.admin).invitation
        for attempt in [
            { _ = try await acme.invitations.invite(email: "bob@example.com", role: .responder, external: false, by: responder) },
            { try await acme.invitations.revokeInvitation(invitation.id, by: responder) },
        ] as [@Sendable () async throws -> Void] {
            let error = await #expect(throws: NexusHTTPError.self) { try await attempt() }
            #expect(error?.status == .forbidden)
        }
    }
}

@Test("An invitation needs a valid email, and an admin is always internal")
func invitationsAreChecked() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        var error = await #expect(throws: ValidationErrors.self) { try await acme.invite("alice@example.com", as: .admin, external: true) }
        #expect(messages(error) == ["An admin is always internal"])
        error = await #expect(throws: ValidationErrors.self) { try await acme.invite("alice") }
        #expect(error?.fieldErrors["email"] == ["Enter a valid email address"])
        #expect(try await acme.invitations.openInvitations(in: acme.organization.id).isEmpty)
    }
}

@Test("Registering from an invitation joins its organization, without starting one")
func registeringFromAnInvitation() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let token = try await acme.invite("alice@example.com", as: .responder)
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()

        let invitation = try await browser.get("/invitations/\(token)")
        #expect(invitation.text.contains("<h1>Join Acme</h1>"))
        #expect(invitation.text.contains("ada@vigie.test invited <strong>alice@example.com</strong> as a responder."))
        #expect(invitation.text.contains(#"href="/auth/register?invitation=\#(token)""#))
        #expect(!invitation.text.contains("<%"))

        let form = try await browser.get("/auth/register?invitation=\(token)")
        #expect(form.text.contains(#"value="alice@example.com" autocomplete="email" readonly"#))
        #expect(!form.text.contains(#"name="organization""#))
        #expect(form.text.contains("<h1>Join Acme</h1>"))

        // Another email than the invitation's is refused.
        let refused = try await browser.post("/auth/register", form: [
            "name": "Test person", "email": "mallory@example.com", "password": "a-long-password", "invitation": token, "_csrf_token": csrf(form),
        ])
        #expect(refused.status.code == 422)
        #expect(refused.text.contains("This invitation is for another email"))
        #expect(try await repo.query(User.self).where { $0.email == "mallory@example.com" }.first() == nil)

        let joined = try await browser.post("/auth/register", form: [
            "name": "Test person", "email": "alice@example.com", "password": "a-long-password", "invitation": token, "_csrf_token": csrf(form),
        ])
        #expect(joined.header(.location) == "/monitors")
        let alice = try #require(try await repo.query(User.self).where { $0.email == "alice@example.com" }.first())
        #expect(try await OrganizationsContext(repo: repo).organizations(of: alice.id).map(\.name) == ["Acme"])
        #expect(try await Member.of(alice, in: acme.organization.id, repo: repo)?.role == .responder)
        #expect(try await browser.get("/monitors").text.contains("Welcome to Acme"))

        let used = try await browser.get("/invitations/\(token)")
        #expect(used.status == .notFound)
        #expect(used.text.contains("This invitation no longer works"))
        await app.shutdown()
    }
}

@Test("Someone with an account logs in from the invitation, comes back to it, and joins")
func joiningWithAnAccount() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let token = try await acme.invite("alice@example.com")
        let (alice, _) = try await AccountsContext(repo: repo).register(
            email: "alice@example.com", password: "a-long-password", organization: "Alice Co"
        )
        let (bob, bobsToken) = try await AccountsContext(repo: repo).register(
            email: "bob@example.com", password: "a-long-password", organization: "Bob Co"
        )
        let app = try await TestApp(Vigie.self, repository: repo)

        // Someone else's account sees whose invitation it is, and no way to join.
        let bobs = app.browser()
        await bobs.signIn(bob, token: bobsToken)
        let elsewhere = try await bobs.get("/invitations/\(token)")
        #expect(elsewhere.text.contains("You're logged in as bob@example.com. This invitation is for alice@example.com"))
        #expect(!elsewhere.text.contains(#"action="/invitations/"#))

        let browser = app.browser()
        _ = try await browser.get("/invitations/\(token)")
        let login = try await browser.get("/auth/login")
        let loggedIn = try await browser.post("/auth/login", form: [
            "email": "alice@example.com", "password": "a-long-password", "_csrf_token": csrf(login),
        ])
        #expect(loggedIn.header(.location) == "/invitations/\(token)")

        let page = try await browser.get("/invitations/\(token)")
        #expect(page.text.contains(#"action="/invitations/\#(token)""#))
        #expect(page.text.contains("Join Acme</button>"))
        #expect(!page.text.contains("<%"))
        let joined = try await browser.post("/invitations/\(token)", form: ["_csrf_token": csrf(page)])
        #expect(joined.header(.location) == "/monitors")
        #expect(try await Member.of(alice, in: acme.organization.id, repo: repo)?.role == .responder)
        // Vigie switched to Acme.
        #expect(try await browser.get("/monitors").text.contains(#"<span class="org-label">Acme</span></summary>"#))
        await app.shutdown()
    }
}

@Test("On the organization page, an admin invites, resends and revokes; others see no invitation")
func organizationPageInvites() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await Acme(repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme.organization, role: .observer, in: repo)
        func open(_ url: String, as user: User) async throws -> LiveSession<Connected<OrganizationLive>> {
            try await connect(OrganizationLive(), at: url, as: user, in: acme.organization.id, repo: repo, mailer: acme.mailer)
        }

        let page = try await open("/organization?invite", as: acme.ada)
        #expect(await page.html.contains("Invite a member"))
        _ = try await page.handle(LiveEvent(name: "invite", values: ["email": ["alice"], "role": ["responder"]]))
        #expect(await page.html.contains("Enter a valid email address"))
        let sent = try await page.handle(LiveEvent(name: "invite", values: ["email": ["alice@example.com"], "role": ["observer"]]))
        #expect(sent.navigation == LiveNavigation(kind: .patch, url: "/organization"))
        #expect(await page.html.contains("Invitation sent to alice@example.com."))
        #expect(await page.html.contains("<h2>Invited</h2>"))
        #expect(await acme.mailer.sentEmails.count == 1)

        let invitation = try #require(try await acme.invitations.openInvitations(in: acme.organization.id).first)
        let resent = try await page.handle(LiveEvent(name: "resend", values: ["id": [invitation.id.uuidString]]))
        #expect(resent.navigation == nil)
        #expect(await page.html.contains("Invitation sent again to alice@example.com."))
        #expect(await acme.mailer.sentEmails.count == 2)

        // The observer sees neither the invitations nor the invite modal.
        let observer = try await open("/organization?invite", as: olive)
        #expect(await !observer.html.contains("alice@example.com"))
        #expect(await !observer.html.contains(#"id="organization-modal""#))

        let fresh = try #require(try await acme.invitations.openInvitations(in: acme.organization.id).first)
        let revoke = try await open("/organization?revoke=\(fresh.id)", as: acme.ada)
        #expect(await revoke.html.contains("Revoke the invitation to alice@example.com?"))
        _ = try await revoke.handle(LiveEvent(name: "revoke", values: [:]))
        #expect(await !revoke.html.contains("<h2>Invited</h2>"))
        #expect(try await acme.trail().last?.action == "invitation.revoked")
    }
}
