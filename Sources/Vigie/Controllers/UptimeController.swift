import Roost

/// What reaches Vigie from outside, without an account: a cron job's heartbeat ping, and
/// the public SVG badge of a monitor's last day.
@Controller
struct UptimeController {
    func ping() async throws -> Connection {
        let token = conn.params["token"] ?? ""
        guard try await UptimeContext(conn).ping(token: token) != nil else { throw NexusHTTPError(.notFound, message: "No heartbeat here") }
        return conn.text("ok")
    }

    func badge() async throws -> Connection {
        guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No badge here")
        }

        let history = try await UptimeContext(conn).badgeHistory(of: id, since: .now.addingTimeInterval(-86400))
        return conn
            .data(Data(BadgeView(history: history).render().utf8), contentType: "image/svg+xml")
            .putRespHeader(.cacheControl, "public, max-age=60")
    }
}
