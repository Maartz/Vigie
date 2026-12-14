import Roost

/// The API's monitors: read with any token; a write token schedules and ends their
/// maintenance windows.
@Controller
struct APIMonitorController {
    /// GET /api/v1/monitors: the monitors Vigie checks, archived ones left out, in the
    /// order they were added; `?page=` and `?per_page=` (50, at most 100).
    func index() async throws -> Connection {
        try await conn.api {
            let (number, size) = try API.requestedPage(conn)
            let (monitors, pagination) = try await context().list(page: number, size: size)
            return try conn.api(API.Monitors(monitors: monitors.map(API.MonitorBody.init), page: API.PageBody(pagination)))
        }
    }

    /// GET /api/v1/monitors/:id
    func show() async throws -> Connection {
        try await conn.api {
            let context = try context()
            let monitor = try await monitor(in: context)
            let now = Date.now
            let checks = try await context.checks(of: monitor, since: now.addingTimeInterval(-24 * 3600))
            let open = try await context.incidents(of: monitor, limit: 1).first { !$0.isClosed }
            let windows = try await context.maintenance(of: monitor, now: now).filter { !$0.isOver(at: now) }
            return try conn.api(API.MonitorDetail(
                monitor: API.MonitorBody(monitor), uptime24h: MonitorHistory(monitor: monitor, checks: checks).uptime.map(Self.rounded),
                openIncidentId: open?.id, maintenance: windows.map { API.MaintenanceBody($0, now: now) }
            ))
        }
    }

    /// POST /api/v1/monitors/:id/maintenance, with `{"minutes": 30, "reason": "Deploy"}`
    /// and an optional `starts_at`, ISO 8601: now when left out.
    func maintenance() async throws -> Connection {
        try await conn.api {
            struct Request: Decodable, Sendable {
                let minutes: Int
                let reason: String
                let startsAt: Date?
            }
            let client = try writer()
            let request = try conn.decode(as: Request.self, decoder: API.decoder)
            let now = Date.now
            let window = try await MaintenanceContext(member: client.member, repo: conn.repo(), via: client.label, jobs: conn[JobQueueKey.self])
                .schedule(monitorId(), startsAt: request.startsAt ?? now, minutes: request.minutes, reason: request.reason, now: now)
            return try conn.api(API.MaintenanceBody(window, now: now), status: .created)
        }
    }

    /// DELETE /api/v1/maintenance/:id: cancels a planned window, or ends a running one now.
    func endMaintenance() async throws -> Connection {
        try await conn.api {
            let client = try writer()
            guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)) else {
                throw NexusHTTPError(.notFound, message: "No maintenance window here")
            }
            try await MaintenanceContext(member: client.member, repo: conn.repo(), via: client.label, jobs: conn[JobQueueKey.self]).cancel(id)
            var done = conn
            done.response.status = .noContent
            done.isHalted = true
            return done
        }
    }

    private func context() throws -> MonitorsContext {
        try MonitorsContext(member: conn.apiClient.member, repo: conn.repo())
    }

    /// The monitor of `:id` in the token's organization; a 404 that says so otherwise.
    private func monitor(in context: MonitorsContext) async throws -> Monitor {
        do {
            return try await context.get(monitorId())
        } catch SpectroError.notFound(_, _) {
            throw NexusHTTPError(.notFound, message: "No monitor here")
        }
    }

    private func monitorId() throws -> UUID {
        guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No monitor here")
        }
        return id
    }

    /// The client, if its token writes; 403 otherwise.
    private func writer() throws -> ApiTokensContext.Client {
        let client = try conn.apiClient
        guard client.token.access == .write else {
            throw NexusHTTPError(.forbidden, message: "This token only reads: create a read and write token")
        }
        return client
    }

    /// 99.31 rather than 99.30555…
    static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}
