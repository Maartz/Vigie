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