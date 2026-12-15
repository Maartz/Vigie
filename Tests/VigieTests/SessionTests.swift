import Roost
import RoostTest
import Testing
@testable import Vigie

/// Sessions live in their cookie (FRICTIONS #32): another server, like the same one
/// restarted, opens them, and signing out ends every copy of the cookie.
@Test("A session survives a restart, and signing out ends every copy of it")
func cookieSessions() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let restarted = try await TestApp(Vigie.self, repository: repo)
        do {
            try await signInThenOut(on: app, checkingOn: restarted)
        } catch {
            await app.shutdown()
            await restarted.shutdown()
            throw error
        }
        await app.shutdown()
        await restarted.shutdown()
    }
}

private func signInThenOut(on app: TestApp<Vigie>, checkingOn restarted: TestApp<Vigie>) async throws {
    let ada = app.browser()
    let form = try await ada.get("/auth/register")
    let signedUp = try await ada.post("/auth/register", form: [
        "name": "Test person", "email": "ada@vigie.test", "password": "a-long-password", "organization": "Acme", "_csrf_token": csrf(form),
    ])
    // The cookie as the browser keeps it, sent from somewhere else.
    let copy = signedUp.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    #expect(try await restarted.get("/monitors", headers: ["Cookie": copy]).status.code == 200)

    // Signing out revokes the session's token in the database, so the copy stops working.
    let token = try csrf(await ada.get("/monitors/new"))
    _ = try await ada.post("/auth/logout", form: ["_method": "DELETE", "_csrf_token": token])
    #expect(try await restarted.get("/monitors", headers: ["Cookie": copy]).header("Location") == "/auth/login")
}
