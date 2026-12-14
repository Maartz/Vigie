import Roost

/// What the API writes, one type per resource. Keys come out in snake_case, and every
/// key is always there: an empty value is `null` (`@Nullable`), not a missing key.
extension API {
    struct MonitorBody: Encodable, Sendable {
        let id: UUID
        let name: String
        let kind: String
        /// nil for a heartbeat monitor, which Vigie doesn't call.
        @Nullable var url: String?
        @Nullable var periodMinutes: Int?
        /// up, down, maintenance, or pending before the first check.
        let status: String
        @Nullable var latencyMs: Int?
        @Nullable var lastCheckedAt: Date?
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
        @Nullable var uptime24h: Double?
        @Nullable var openIncidentId: UUID?
        /// Running and planned, the soonest first.
        let maintenance: [MaintenanceBody]

        /// The snake_case strategy leaves `uptime24h` whole: a digit doesn't start a word.
        enum CodingKeys: String, CodingKey {
            case monitor, uptime24h = "uptime_24h", openIncidentId, maintenance
        }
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
        @Nullable var recoveredAt: Date?
        @Nullable var closedAt: Date?
        /// What the responder who closed it wrote.
        @Nullable var cause: String?
        @Nullable var assignee: String?
        /// The stage of the last public update; nil before the first.
        @Nullable var publicStage: String?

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

/// An optional the API writes as `null` when empty. A synthesized `Encodable` leaves an
/// empty optional's key out, and a client then can't tell an empty value from a typo.
@propertyWrapper
struct Nullable<Value: Encodable & Sendable>: Encodable, Sendable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) {
        self.wrappedValue = wrappedValue
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue {
            try container.encode(wrappedValue)
        } else {
            try container.encodeNil()
        }
    }
}
