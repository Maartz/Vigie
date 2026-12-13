import Roost
import RoostTest
import Testing
@testable import Vigie

func makeUser(_ email: String, in repo: any Repo) async throws -> User {
    var user = User()
    user.email = email
    user.hashedPassword = "unused"
    return try await repo.insert(user)
}

/// Creates the monitor the way the app does: through the owner's context.
func makeMonitor(_ name: String, for owner: User, in repo: any Repo) async throws -> Monitor {
    let changes = try FormValues(["name": name, "kind": "http", "url": "http://127.0.0.1:9"]).decode(Monitor.editable)
    return try await monitors(of: owner, in: repo).create(changes)
}

/// The context the user's pages use: their organization's monitors, with their role there.
func monitors(of user: User, in repo: any Repo) async throws -> MonitorsContext {
    try await MonitorsContext(member: member(user, in: repo), repo: repo)
}

/// The user acting in their organization, the one `organization(of:in:)` gives.
func member(_ user: User, in repo: any Repo) async throws -> Member {
    try #require(try await Member.of(user, in: organization(of: user, in: repo), repo: repo))
}

/// The organization a test user works in, created on first use with them as its responder,
/// so they get its alerts.
func organization(of user: User, in repo: any Repo) async throws -> UUID {
    if let first = try await OrganizationsContext(repo: repo).organizations(of: user.id).first {
        return first.id
    }
    var organization = Organization()
    organization.name = user.email
    let created = try await repo.insert(organization)
    try await addMember(user, to: created, role: .responder, in: repo)
    return created.id
}

/// An organization created the way registration does, with `admin` as its admin.
func makeOrganization(_ name: String, admin: User, in repo: any Repo) async throws -> Organization {
    try await OrganizationsContext(repo: repo).create(name: name, admin: admin).0
}

@discardableResult
func addMember(
    _ user: User, to organization: Organization, role: Membership.Role, external: Bool = false, in repo: any Repo
) async throws -> Membership {
    var membership = Membership()
    membership.organizationId = organization.id
    membership.userId = user.id
    membership.role = role
    membership.external = external
    return try await repo.insert(membership)
}

/// The CSRF token of the form on `page`.
func csrf(_ page: TestResponse) throws -> String {
    let match = try #require(page.text.firstMatch(of: #/name="_csrf_token" value="([^"]+)"/#))
    return String(match.1)
}
