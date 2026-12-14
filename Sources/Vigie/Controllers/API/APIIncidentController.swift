import Roost

/// The API's incidents, read with any token.
@Controller
struct APIIncidentController {
    /// GET /api/v1/incidents: the open ones, or all with `?state=all`, the latest first;
    /// `?page=` and `?per_page=` (50, at most 100).
    func index() async throws -> Connection {
        try await conn.api {
            let state = conn.queryParams["state"] ?? "open"
            guard state == "open" || state == "all" else {
                var errors = ValidationErrors()
                errors.add(field: "state", "Use open or all")
                throw errors
            }
            let (number, size) = try API.requestedPage(conn)
            let repo = conn.repo()
            let organizationId = try conn.apiClient.organizationId
            let monitors = try await repo.query(Monitor.self).where { $0.organizationId == organizationId }.all()
            let ids = monitors.map(\.id)
            guard !ids.isEmpty else {
                return try conn.api(API.Incidents(incidents: [], page: API.PageBody(Pagination(number: number, size: size))))
            }
            let query = state == "open"
                ? repo.query(Incident.self).where { $0.monitorId.in(ids) && $0.closedAt.isNull() }
                : repo.query(Incident.self).where { $0.monitorId.in(ids) }
            let (incidents, pagination) = try await query.orderBy(\.startedAt, .desc).orderBy(\.id, .asc)
                .paginate(number, size: size, clamped: false)
            return try await conn.api(API.Incidents(incidents: Self.bodies(incidents, monitors: monitors, repo: repo), page: API.PageBody(pagination)))
        }
    }

    /// GET /api/v1/incidents/:id, with its public updates.
    func show() async throws -> Connection {
        try await conn.api {
            let repo = conn.repo()
            let organizationId = try conn.apiClient.organizationId
            guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)),
                  let incident = try await repo.get(Incident.self, id: id),
                  let monitor = try await repo.get(Monitor.self, id: incident.monitorId),
                  monitor.organizationId == organizationId
            else {
                throw NexusHTTPError(.notFound, message: "No incident here")
            }
            let updates = try await repo.query(StatusUpdate.self).where { $0.incidentId == id }.orderBy(\.createdAt, .desc).all()
            let body = try await Self.bodies([incident], monitors: [monitor], repo: repo)[0]
            return try conn.api(API.IncidentDetail(
                incident: body, updates: updates.map { API.UpdateBody(stage: $0.stage.rawValue, message: $0.message, createdAt: $0.createdAt) }
            ))
        }
    }

    /// The incidents with their monitor, assignee and last public stage, in three queries.
    private static func bodies(_ incidents: [Incident], monitors: [Monitor], repo: any Repo) async throws -> [API.IncidentBody] {
        guard !incidents.isEmpty else { return [] }
        let assignees = incidents.compactMap(\.assigneeId)
        let users = assignees.isEmpty ? [] : try await repo.query(User.self).where { $0.id.in(assignees) }.all()
        let updates = try await repo.query(StatusUpdate.self)
            .where { $0.incidentId.in(incidents.map(\.id)) }
            .orderBy(\.createdAt, .desc)
            .all()
        return incidents.compactMap { incident in
            guard let monitor = monitors.first(where: { $0.id == incident.monitorId }) else { return nil }
            return API.IncidentBody(
                incident, monitor: monitor,
                assignee: incident.assigneeId.flatMap { id in users.first { $0.id == id }?.email },
                stage: updates.first { $0.incidentId == incident.id }?.stage
            )
        }
    }
}
