import Roost

/// For the host's health check: answers only when the database does.
@Controller
struct HealthController {
    func show() async throws -> Connection {
        try await conn.repo().executeRawSQL("SELECT 1")
        return conn.text("ok")
    }
}
