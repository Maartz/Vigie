import Roost

/// What answers an API path no route matches: a JSON 404, where the router would send an
/// empty one.
@Controller
struct APIController {
    func missing() async throws -> Connection {
        try conn.api(API.Failure(error: "No such endpoint: see GET /api/v1/monitors and GET /api/v1/incidents"), status: .notFound)
    }
}
