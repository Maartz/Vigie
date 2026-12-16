import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// What the user does in the organization, through its members context.
private func members(as user: User, in organization: Organization, repo: any Repo) async throws -> OrganizationsContext {
    try await OrganizationsContext(member: #require(Member.of(user, in: organization.id, repo: repo)), repo: repo)
}

private func trail(of organization: UUID, in repo: any Repo) async throws -> [AuditEvent] {
    try await repo.query(AuditEvent.self).where { $0.organizationId == organization }.orderBy(\.id, .asc).all()
}

private func details(_ event: AuditEvent?) throws -> [String: String] {
    try JSONDecoder().decode([String: String].self, from: Data(#require(event).details.utf8))
}

@Test("The last active admin can't step down or be deactivated; with another admin, they can")
func lastAdminStays() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let admin = try await members(as: ada, in: acme, repo: repo)
        let adas = try admin.actor.membership.id
        func refusesTheLastAdmin(_ attempt: @Sendable () async throws -> Void) async {
            let error = await #expect(throws: ValidationErrors.self) { try await attempt() }
            #expect(messages(error) == ["An organization keeps at least one active admin"])
        }
        await refusesTheLastAdmin { try await admin.changeRole(adas, to: .responder, external: false, reason: "Stepping down") }
        await refusesTheLastAdmin { try await admin.deactivate(adas, reason: "Leaving") }

        let bob = try await makeUser("bob@vigie.test", in: repo)
        let bobs = try await addMember(bob, to: acme, role: .admin, in: repo).id
        try await admin.deactivate(bobs, reason: "Bob left")
        await refusesTheLastAdmin { try await admin.changeRole(adas, to: .responder, external: false, reason: "Stepping down") }
        try await admin.reactivate(bobs, as: .admin, reason: "Bob is back")
        try await admin.changeRole(adas, to: .responder, external: false, reason: "Bob runs it now")
        #expect(try await Member.of(ada, in: acme.id, repo: repo)?.role == .responder)
    }
}

@Test("Changing a role, deactivating and reactivating each need a reason")
func reasonsAreRequired() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, in: repo).id
        let admin = try await members(as: ada, in: acme, repo: repo)
        for attempt in [
            { try await admin.changeRole(rexs, to: .observer, external: false, reason: "  ") },
            { try await admin.deactivate(rexs, reason: "") },
        ] as [@Sendable () async throws -> Void] {
            let error = await #expect(throws: ValidationErrors.self) { try await attempt() }
            #expect(error?.fieldErrors["reason"] == ["Give a reason"])
        }
        try await admin.deactivate(rexs, reason: "Contract ended")
        let error = await #expect(throws: ValidationErrors.self) { try await admin.reactivate(rexs, as: .responder, reason: "\n") }
        #expect(error?.fieldErrors["reason"] == ["Give a reason"])
    }
}

@Test("Role changes, deactivations and reactivations are audited with their reason")
func roleChangesAreAudited() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, in: repo).id
        let admin = try await members(as: ada, in: acme, repo: repo)
        try await admin.changeRole(rexs, to: .observer, external: true, reason: "Read-only for the audit")
        try await admin.deactivate(rexs, reason: "Audit done")
        try await admin.reactivate(rexs, as: .responder, reason: "Back on call")

        let events = try await trail(of: acme.id, in: repo)
        #expect(events.map(\.action) == ["organization.created", "member.role_changed", "member.deactivated", "member.reactivated"])
        let changed = events[1]
        #expect(try details(changed) == ["member": "rex@vigie.test", "from": "responder", "to": "observer", "external": "no → yes"])
        #expect(changed.reason == "Read-only for the audit")
        #expect(changed.subjectType == "membership")
        #expect(changed.subjectId == rexs.uuidString)
        #expect(changed.actorEmail == "ada@vigie.test")
        #expect(try details(events[2]) == ["member": "rex@vigie.test", "role": "observer"])
        #expect(events[2].reason == "Audit done")
        #expect(try details(events[3]) == ["member": "rex@vigie.test", "role": "responder"])
        #expect(events[3].reason == "Back on call")
    }
}

@Test("Reactivating a member gives their access back, with the role the admin chose")
func reactivationRestoresAccess() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, in: repo).id
        let admin = try await members(as: ada, in: acme, repo: repo)
        try await admin.deactivate(rexs, reason: "Contract ended")
        #expect(try await Member.of(rex, in: acme.id, repo: repo) == nil)
        try await admin.reactivate(rexs, as: .observer, reason: "Consulting again")
        #expect(try await Member.of(rex, in: acme.id, repo: repo)?.role == .observer)
    }
}

@Test("An admin is always internal")
func adminsAreInternal() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, external: true, in: repo).id
        let admin = try await members(as: ada, in: acme, repo: repo)
        var error = await #expect(throws: ValidationErrors.self) {
            try await admin.changeRole(rexs, to: .admin, external: true, reason: "Promotion")
        }
        #expect(messages(error) == ["An admin is always internal"])
        try await admin.deactivate(rexs, reason: "Contract ended")
        error = await #expect(throws: ValidationErrors.self) { try await admin.reactivate(rexs, as: .admin, reason: "Promotion") }
        #expect(messages(error) == ["An admin is always internal"])
        // Hired: no longer external, they can be an admin.
        try await admin.reactivate(rexs, as: .responder, reason: "Hired")
        try await admin.changeRole(rexs, to: .admin, external: false, reason: "Promotion")
        #expect(try await Member.of(rex, in: acme.id, repo: repo)?.role == .admin)
    }
}

@Test("Every member sees the members; only admins change them")
func everyoneSeesTheMembers() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, in: repo).id
        try await members(as: ada, in: acme, repo: repo).deactivate(rexs, reason: "Contract ended")

        for user in [olive, ada] {
            let list = try await members(as: user, in: acme, repo: repo).members()
            // Active members first, the deactivated after.
            #expect(list.map(\.user.email) == ["ada@vigie.test", "olive@vigie.test", "rex@vigie.test"])
        }
        let observer = try await members(as: olive, in: acme, repo: repo)
        for attempt in [
            { try await observer.changeRole(rexs, to: .admin, external: false, reason: "Why not") },
            { try await observer.reactivate(rexs, as: .responder, reason: "Why not") },
            { _ = try await OrganizationsContext(repo: repo).rename(acme.id, to: "Olive Corp", by: observer.actor) },
        ] as [@Sendable () async throws -> Void] {
            let error = await #expect(throws: NexusHTTPError.self) { try await attempt() }
            #expect(error?.status == .forbidden)
        }
    }
}

@Test("An admin sees Nobody gets alerts until the organization has an active responder")
func noResponderBanner() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, token) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let acme = try #require(try await OrganizationsContext(repo: repo).organizations(of: ada.id).first)
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        #expect(try await browser.get("/monitors").text.contains("Nobody gets alerts"))
        #expect(try await browser.get("/organization").text.contains("Nobody gets alerts"))

        let rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        #expect(try await !browser.get("/monitors").text.contains("Nobody gets alerts"))
        #expect(try await !browser.get("/organization").text.contains("Nobody gets alerts"))
        await app.shutdown()
    }
}

@Test("The organization page: everyone reads the members, admins change them in modals")
func organizationPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let olive = try await makeUser("olive@vigie.test", in: repo)
        try await addMember(olive, to: acme, role: .observer, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, in: repo).id
        func open(_ url: String, as user: User) async throws -> LiveSession<Connected<OrganizationLive>> {
            try await connect(OrganizationLive(), at: url, as: user, in: acme.id, repo: repo)
        }

        // An observer reads the members, without a control or a modal.
        let observer = try await open("/organization?role=\(rexs)", as: olive)
        #expect(await observer.html.contains("rex@vigie.test"))
        #expect(await !observer.html.contains("Change role"))
        #expect(await !observer.html.contains(#"id="organization-modal""#))

        // Without a reason, the modal stays open and says why; with one, it closes on the new role.
        let admin = try await open("/organization?role=\(rexs)", as: ada)
        #expect(await admin.html.contains("Change the role of rex@vigie.test"))
        let refused = try await admin.handle(LiveEvent(name: "change_role", values: ["role": ["observer"], "reason": [""]]))
        #expect(refused.navigation == nil)
        #expect(await admin.html.contains("Give a reason"))
        let changed = try await admin.handle(LiveEvent(name: "change_role", values: ["role": ["observer"], "reason": ["Read-only"]]))
        #expect(changed.navigation == LiveNavigation(kind: .patch, url: "/organization"))
        #expect(await !admin.html.contains(#"id="organization-modal""#))
        #expect(try await Member.of(rex, in: acme.id, repo: repo)?.role == .observer)

        // The last admin's refusal shows above the form.
        let adas = try #require(try await Member.of(ada, in: acme.id, repo: repo)).membership.id
        let deactivate = try await open("/organization?deactivate=\(adas)", as: ada)
        _ = try await deactivate.handle(LiveEvent(name: "deactivate", values: ["reason": ["Leaving"]]))
        #expect(await deactivate.html.contains("An organization keeps at least one active admin"))

        let rename = try await open("/organization?rename", as: ada)
        _ = try await rename.handle(LiveEvent(name: "rename", values: ["name": ["  Acme Corp "]]))
        #expect(await rename.html.contains("<h1>Acme Corp</h1>"))
        let renamed = try await trail(of: acme.id, in: repo).last
        #expect(renamed?.action == "organization.renamed")
        #expect(try details(renamed) == ["name": "Acme → Acme Corp"])
    }
}

@Test("Anyone starts a new organization, as its admin, and works in it")
func newOrganizationSwitches() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, token) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        let page = try await browser.get("/organization?new")
        #expect(page.text.contains(#"action="/organizations""#))

        let blank = try await browser.post("/organizations", form: ["name": " ", "_csrf_token": csrf(page)])
        #expect(blank.status.code == 302 || blank.status.code == 303)
        #expect(try await OrganizationsContext(repo: repo).organizations(of: ada.id).map(\.name) == ["Acme"])

        _ = try await browser.post("/organizations", form: ["name": "Globex", "_csrf_token": csrf(page)])
        let organizations = try await OrganizationsContext(repo: repo).organizations(of: ada.id)
        #expect(organizations.map(\.name) == ["Acme", "Globex"])
        let globex = try #require(organizations.last)
        #expect(try await Member.of(ada, in: globex.id, repo: repo)?.role == .admin)
        #expect(try await trail(of: globex.id, in: repo).map(\.action) == ["organization.created"])
        // The switcher now shows Globex as the current organization.
        #expect(try await browser.get("/monitors").text.contains(#"<span class="org-label">Globex</span></summary>"#))
        await app.shutdown()
    }
}
