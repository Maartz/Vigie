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

/// A live page bound to one reader's request, so that ESW's `LiveSession` can drive it
/// as the browser would. RoostTest has no live client: an event needs the page's stream
/// open, and `TestApp` can't hold it open (FRICTIONS #54).
struct Connected<Page: LivePage>: Interactive {
    let page: Page
    let conn: Connection

    func mount(_ context: LiveContext) async throws -> Page.State {
        try await page.mount(conn, context: context)
    }

    func handleParams(_ location: LiveLocation, state: Page.State) async throws -> Page.State {
        try await page.handleParams(location, state: state, conn: conn)
    }

    func handleEvent(_ event: LiveEvent, state: Page.State) async throws -> Page.State {
        try await page.handleEvent(event, state: state, conn: conn)
    }

    func render(_ state: Page.State) -> ESWLiveRender {
        page.render(state)
    }
}

/// The request of `user` working in `organization`, at `url`. Its mail goes to `mailer`.
func request(
    _ url: String, as user: User, in organization: UUID, repo: any Repo, mailer: any MailDelivery = TestDelivery()
) -> Connection {
    Connection(request: HTTPRequest(method: .get, scheme: "http", authority: "vigie.test", path: url))
        .assign(RepositoryKey.self, value: repo)
        .assign(MailerKey.self, value: mailer)
        .setCurrentUser(user)
        .putSessionValue(OrganizationsContext.sessionKey, organization.uuidString)
}

/// `page` as `user` opens it at `url`, connected. `parameters` are the route's, such as `id`.
func connect<Page: LivePage>(
    _ page: Page, at url: String, as user: User, in organization: UUID, repo: any Repo,
    parameters: [String: String] = [:], mailer: any MailDelivery = TestDelivery()
) async throws -> LiveSession<Connected<Page>> {
    let conn = request(url, as: user, in: organization, repo: repo, mailer: mailer)
    let context = LiveContext(parameters: parameters, location: LiveLocation(url: url))
    let session = try await LiveSession(view: Connected(page: page, conn: conn), context: context)
    _ = try await session.connect()
    return session
}

/// Every message a refusal carries, on its fields or not.
func messages(_ errors: ValidationErrors?) -> [String] {
    guard let errors else { return [] }
    return errors.fieldErrors.values.flatMap { $0 } + errors.modelErrors
}
