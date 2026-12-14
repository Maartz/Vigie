import Testing
import RoostTest
@testable import Vigie

@Test("The app responds through its real middleware")
func welcome() async throws {
    let app = try await TestApp(Vigie.self, database: .some(nil))
    let response = try await app.get("/")
    #expect(response.status.code == 200)
    #expect(response.text.contains("Welcome to Vigie"))
}

@Test("The health check answers once the database does, without logging in")
func health() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let response = try await app.get("/health")
        #expect(response.status.code == 200)
        #expect(response.text == "ok")
        await app.shutdown()
    }
}