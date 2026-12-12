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
    return try await MonitorsContext(repo: repo, userId: owner.id).create(changes)
}

/// The CSRF token of the form on `page`.
func csrf(_ page: TestResponse) throws -> String {
    let match = try #require(page.text.firstMatch(of: #/name="_csrf_token" value="([^"]+)"/#))
    return String(match.1)
}
