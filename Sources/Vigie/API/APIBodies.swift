import Roost

/// What the API writes, one type per resource. Keys come out in snake_case.
extension API {
    struct MonitorBody: Encodable, Sendable {
        let id: UUID
        let name: String
        let kind: String
        /// nil for a heartbeat monitor, which Vigie doesn't call.
        let url: String?
        let periodMinutes: Int?
        /// up, down, maintenance, or pending before the first check.
        let status: String
        let latencyMs: Int?
        let lastCheckedAt: Date?
        let archived: Bool

        init(_ monitor: Monitor) {
            id = monitor.id
            name = monitor.name
            kind = monitor.kind
            url = monitor.isHeartbeat ? nil : monitor.url
            periodMinutes = monitor.isHeartbeat ? monitor.periodMinutes : nil
            status = monitor.lastStatus ?? "pending"
            latencyMs = monitor.lastLatencyMs
            lastCheckedAt = monitor.lastCheckedAt
            archived = monitor.isArchived
        }
    }

    /// A monitor with its last day, its open incident and its maintenance windows.
    struct MonitorDetail: Encodable, Sendable {
        let monitor: MonitorBody
        /// Percent of the last 24 hours' checks that answered, maintenance left out; nil
        /// without a check.
        let uptime24h: Double?
        let openIncidentId: UUID?
        /// Running and planned, the soonest first.
        let maintenance: [MaintenanceBody]
    }

    struct MaintenanceBody: Encodable, Sendable {
        let id: UUID
        let monitorId: UUID
        let startsAt: Date
        let endsAt: Date
        let reason: String
        /// running, planned or over.
        let state: String

        init(_ window: MaintenanceWindow, now: Date = .now) {
            id = window.id
            monitorId = window.monitorId
            startsAt = window.startsAt
            endsAt = window.endsAt
            reason = window.reason
            state = window.isActive(at: now) ? "running" : window.isUpcoming(at: now) ? "planned" : "over"
        }
    }

    struct IncidentBody: Encodable, Sendable {
        let id: UUID
        let monitorId: UUID
        let monitorName: String
        let startedAt: Date
        /// When the monitor answered again; nil while it's down.
        let recoveredAt: Date?
        let closedAt: Date?
        /// What the responder who closed it wrote.
        let cause: String?
        let assignee: String?
        /// The stage of the last public update; nil before the first.
        let publicStage: String?

        init(_ incident: Incident, monitor: Monitor, assignee: String?, stage: StatusUpdate.Stage?) {
            id = incident.id
            monitorId = monitor.id
            monitorName = monitor.name
            startedAt = incident.startedAt
            recoveredAt = incident.endedAt
            closedAt = incident.closedAt
            cause = incident.cause
            self.assignee = assignee
            publicStage = stage?.rawValue
        }
    }

    /// An incident with what its status page says, the newest update first.
    struct IncidentDetail: Encodable, Sendable {
        let incident: IncidentBody
        let updates: [UpdateBody]
    }

    struct UpdateBody: Encodable, Sendable {
        let stage: String
        let message: String
        let createdAt: Date
    }

    /// `{"monitors": […]}` rather than a bare array, so that a field can join later.
    struct Monitors: Encodable, Sendable {
        let monitors: [MonitorBody]
    }

    struct Incidents: Encodable, Sendable {
        let incidents: [IncidentBody]
    }
}
