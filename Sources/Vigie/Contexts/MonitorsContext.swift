import Roost

/// Domain operations depend on a repository, including a transaction repository in tests.
struct MonitorsContext: ResourceContext {
    static let permitted = Monitor.editable
    let organizationId: UUID
    let member: Member?
    let monitors: ScopedRepo<Monitor, UUID>

    init(repo: any Repo, organizationId: UUID) {
        self.organizationId = organizationId
        member = nil
        monitors = repo.scoped(\Monitor.organizationId, to: organizationId)
    }

    init(member: Member, repo: any Repo) {
        organizationId = member.organizationId
        self.member = member
        monitors = repo.scoped(\Monitor.organizationId, to: member.organizationId)
    }

    init(_ conn: Connection) async throws {
        try await self.init(conn, monitor: conn.params["id"].flatMap(UUID.init(uuidString:)))
    }

    init(_ conn: Connection, monitor id: UUID?) async throws {
        let repo = conn.repo()
        if let id, let monitor = try await repo.get(Monitor.self, id: id),
           let member = try await Member.of(conn, in: monitor.organizationId)
        {
            self.init(member: member, repo: repo)
        } else {
            try await self.init(member: Member.current(conn), repo: repo)
        }
    }

    func list() async throws -> [Monitor] {
        try await monitors.query().orderBy(\.createdAt, .asc).all()
    }

    func get(_ id: UUID) async throws -> Monitor {
        try await monitors.get(id)
    }

    func create(_ changes: Changes<Monitor>) async throws -> Monitor {
        try authorize(.manageMonitors)
        let created = try await monitors.repo.atomically { tx in
            let monitor = try await tx.scoped(\Monitor.organizationId, to: organizationId)
                .insert(Monitor.validate(changes.setting(\.pingToken, to: Monitor.newPingToken())))
            try await AuditLog.record(
                "monitor.created", by: member?.user, organization: organizationId,
                subject: ("monitor", monitor.id.uuidString), details: monitor.auditFields, in: tx
            )
            return monitor
        }
        await OrganizationEvent.broadcast(organizationId)
        return created
    }

    func update(_ id: UUID, with changes: Changes<Monitor>) async throws -> Monitor {
        try authorize(.manageMonitors)
        let updated = try await monitors.repo.atomically { tx in
            let monitors = tx.scoped(\Monitor.organizationId, to: organizationId)
            let before = try await monitors.get(id)
            let after = try await monitors.update(id, Monitor.validate(changes))
            let details = before.auditChanges(to: after)
            if !details.isEmpty {
                try await AuditLog.record(
                    "monitor.updated", by: member?.user, organization: organizationId,
                    subject: ("monitor", id.uuidString), details: details, in: tx
                )
            }
            return after
        }
        await OrganizationEvent.broadcast(organizationId)
        return updated
    }

    func delete(_ id: UUID) async throws {
        try authorize(.manageMonitors)
        return try await monitors.delete(id)
    }

    func incidents(of monitor: Monitor, limit: Int = 10) async throws -> [Incident] {
        try await monitors.repo.query(Incident.self)
            .where { $0.monitorId == monitor.id }
            .orderBy(\.startedAt, .desc)
            .limit(limit)
            .all()
    }

    func checks(of monitor: Monitor, since date: Date) async throws -> [Check] {
        try await monitors.repo.query(Check.self)
            .where { $0.monitorId == monitor.id && $0.createdAt >= date }
            .orderBy(\.createdAt, .asc)
            .all()
    }

    func certificate(of monitor: Monitor) async throws -> MonitorCertificate? {
        try await monitors.repo.query(MonitorCertificate.self).where { $0.monitorId == monitor.id }.first()
    }

    func history(since date: Date) async throws -> [MonitorHistory] {
        let monitors = try await list()
        let checks = try await self.monitors.repo.query(Check.self)
            .where { $0.monitorId.in(monitors.map(\.id)) && $0.createdAt >= date }
            .orderBy(\.createdAt, .asc)
            .all()

        let byMonitor = Dictionary(grouping: checks, by: \.monitorId)
        return monitors.map { MonitorHistory(monitor: $0, checks: byMonitor[$0.id] ?? []) }
    }

    func authorize(_ permission: Permission) throws {
        guard member?.can(permission) == true else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
    }
}

extension Monitor {
    static let editable = Permitted<Monitor>(\.name, \.url, \.webhookUrl, \.kind, \.periodMinutes)

    static let periods = [1, 5, 15, 30, 60, 360, 720, 1440]
    static let kind = ["http", "heartbeat"]

    static func validate(_ changes: Changes<Monitor>) async throws -> Changes<Monitor> {
        let target: [ValidatorRule<Changes<Monitor>>] = changes[\.kind] == "heartbeat"
            ? [.requiredValue(\.periodMinutes), .inclusion(\.periodMinutes, in: periods)]
            : [.required(\.url), .custom(\.url) { url in
                ["http", "https"].contains(URLComponents(string: url)?.scheme ?? "") ? nil : "Enter an http:// or https:// URL"
            }]
        return try await changes.trimmingWhitespace().validated(using: [
            .required(\.name),
            .inclusion(\.kind, in: kind),
        ]
            + target + [
                .custom(\.webhookUrl) { url in
                    guard let url else { return nil }
                    let parts = URLComponents(string: url)
                    // local shenanigans
                    let local = Roost.env != .prod && parts?.scheme == "http" && ["127.0.0.1", "localhost"].contains(parts?.host ?? "")
                    return parts?.scheme == "https" || local ? nil : "Enter an https:// URL"
                },
            ])
    }
}

struct MonitorHistory: Sendable {
    let monitor: Monitor
    let checks: [Check]

    var uptime: Double? {
        checks.isEmpty ? nil : Double(checks.filter { $0.status == "up" }.count) * 100 / Double(checks.count)
    }
}

enum MonitorEvent: Codable, Sendable {
    case checked

    static func topic(_ organizationId: UUID) -> String {
        "monitors:\(organizationId)"
    }

    static func topic(monitor id: UUID) -> String {
        "monitor:\(id)"
    }

    static func broadcast(_ event: MonitorEvent = .checked, for monitor: Monitor) async {
        await vigiePubSub.broadcast(event, to: topic(monitor.organizationId))
        await vigiePubSub.broadcast(event, to: topic(monitor: monitor.id))
    }
}

extension MonitorHistory {
    var uptimeText: String {
        uptime.map { "\(($0 * 10).rounded() / 10)%" } ?? "-"
    }

    var downSince: Date? {
        checks.reversed().prefix { $0.status == "down" }.last?.createdAt
    }
}
