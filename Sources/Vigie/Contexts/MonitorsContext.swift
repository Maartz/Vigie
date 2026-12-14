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

    /// The monitors Vigie checks, without the archived ones.
    func list() async throws -> [Monitor] {
        try await monitors.query().where { $0.archivedAt.isNull() }.orderBy(\.createdAt, .asc).all()
    }

    /// The archived monitors, the last archived first.
    func archived() async throws -> [Monitor] {
        try await monitors.query().all()
            .filter(\.isArchived)
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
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
            guard !before.isArchived else { throw Self.refusal("An archived monitor doesn't change") }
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

    /// Vigie stops checking the monitor and it leaves the list; its checks, incidents and
    /// page stay. A monitor waits for a responder to close its incidents.
    func archive(_ id: UUID, reason: String) async throws {
        try authorize(.manageMonitors)
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else {
            var errors = ValidationErrors()
            errors.add(field: "reason", "Give a reason")
            throw errors
        }
        let organizationId = organizationId
        let actor = member?.user
        let archived = try await monitors.repo.atomically { tx in
            // The lock waits for a check being recorded, which may open an incident.
            guard let monitor = try await tx.query(Monitor.self)
                .where({ $0.id == id && $0.organizationId == organizationId }).lock(.update).first()
            else {
                throw NexusHTTPError(.notFound, message: "No monitor here")
            }
            guard !monitor.isArchived else { throw Self.refusal("This monitor is already archived") }
            if try await tx.query(Incident.self).where({ $0.monitorId == id && $0.closedAt.isNull() }).first() != nil {
                throw Self.refusal("Close its incident first")
            }
            let archived = try await tx.update(Monitor.self, id: id, Changes<Monitor>().setting(\.archivedAt, to: Date.now))
            try await AuditLog.record(
                "monitor.archived", by: actor, organization: organizationId,
                subject: ("monitor", id.uuidString), details: ["name": monitor.name], reason: reason, in: tx
            )
            return archived
        }
        await OrganizationEvent.broadcast(organizationId)
        await MonitorEvent.broadcast(for: archived)
    }

    /// Monitors are archived, never deleted. `ResourceContext` asks for this method even
    /// though `MonitorController` routes no delete (FRICTIONS #60).
    func delete(_: UUID) async throws {
        throw NexusHTTPError(.methodNotAllowed, message: "Monitors are archived, not deleted")
    }

    /// Who archived the monitor, when, and why.
    func archival(of monitor: Monitor) async throws -> AuditEvent? {
        guard monitor.isArchived else { return nil }
        let subject = monitor.id.uuidString
        return try await monitors.repo.query(AuditEvent.self)
            .where { $0.organizationId == monitor.organizationId && $0.subjectId == subject && $0.action == "monitor.archived" }
            .orderBy(\.id, .desc)
            .first()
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

    /// The monitor's maintenance windows: those running or to come, soonest first, then
    /// the last three that ended, the latest first.
    func maintenance(of monitor: Monitor, now: Date = .now) async throws -> [MaintenanceWindow] {
        let id = monitor.id
        let current = try await monitors.repo.query(MaintenanceWindow.self)
            .where { $0.monitorId == id && $0.endsAt > now }
            .orderBy(\.startsAt, .asc)
            .all()
        let past = try await monitors.repo.query(MaintenanceWindow.self)
            .where { $0.monitorId == id && $0.endsAt <= now }
            .orderBy(\.endsAt, .desc)
            .limit(3)
            .all()
        return current + past
    }

    func certificate(of monitor: Monitor) async throws -> MonitorCertificate? {
        try await monitors.repo.query(MonitorCertificate.self).where { $0.monitorId == monitor.id }.first()
    }

    func history(since date: Date) async throws -> [MonitorHistory] {
        try await histories(of: list(), since: date)
    }

    /// A page of the monitors Vigie checks, in the order they were added, for the API.
    func list(page number: Int, size: Int) async throws -> (monitors: [Monitor], pagination: Pagination) {
        let (monitors, pagination) = try await self.monitors.query()
            .where { $0.archivedAt.isNull() }
            .orderBy(\.createdAt, .asc)
            .orderBy(\.id, .asc)
            .paginate(number, size: size, clamped: false)
        return (monitors, pagination)
    }

    /// How many monitors a page of the list shows.
    static let pageSize = 25

    /// A page of the monitors Vigie checks, with their checks since `date`: those down
    /// first, then those in maintenance, then the others as they were added.
    func page(_ number: Int, since date: Date, size: Int = Self.pageSize) async throws -> (monitors: [MonitorHistory], pagination: Pagination) {
        let (monitors, pagination) = try await self.monitors.query()
            .where { $0.archivedAt.isNull() }
            .orderBy(sql: { "CASE \($0.lastStatus) WHEN 'down' THEN 0 WHEN 'maintenance' THEN 1 ELSE 2 END" })
            .orderBy(\.createdAt, .asc)
            .orderBy(\.name, .asc)
            .paginate(number, size: size)
        return (try await histories(of: monitors, since: date), pagination)
    }

    /// The list's header, whatever its page: how many monitors, how many in each state,
    /// and those down with their checks since `date`.
    func summary(since date: Date) async throws -> MonitorSummary {
        let checked = self.monitors.query().where { $0.archivedAt.isNull() }
        // In the list's order, which puts them first.
        let down = try await checked.where { $0.lastStatus == "down" }.orderBy(\.createdAt, .asc).orderBy(\.name, .asc).all()
        return try await MonitorSummary(
            total: checked.count(),
            up: checked.where { $0.lastStatus == "up" }.count(),
            maintenance: checked.where { $0.lastStatus == Check.maintenance }.count(),
            pending: checked.where { $0.lastStatus.isNull() }.count(),
            down: histories(of: down, since: date)
        )
    }

    private func histories(of monitors: [Monitor], since date: Date) async throws -> [MonitorHistory] {
        guard !monitors.isEmpty else { return [] }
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

    /// A rule that refuses the change: the form shows it above its buttons.
    private static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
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

/// The monitors list's header.
struct MonitorSummary: Sendable {
    var total = 0
    var up = 0
    var maintenance = 0
    /// Never checked yet.
    var pending = 0
    var down: [MonitorHistory] = []
}

struct MonitorHistory: Sendable {
    let monitor: Monitor
    let checks: [Check]

    /// The share of checks up, leaving out those that failed during maintenance.
    var uptime: Double? {
        let counted = checks.filter { $0.status != Check.maintenance }
        return counted.isEmpty ? nil : Double(counted.filter { $0.status == "up" }.count) * 100 / Double(counted.count)
    }
}

/// A monitor of the organization was checked or changed.
struct MonitorEvent: Codable, Sendable {
    /// Which one, nil for several.
    var monitor: UUID?
    /// False when only its checks moved: its status, its place in the list and the list's
    /// header stay, so a page that doesn't show it has nothing to read again.
    var statusChanged = true

    static let checked = MonitorEvent()

    static func topic(_ organizationId: UUID) -> String {
        "monitors:\(organizationId)"
    }

    static func topic(monitor id: UUID) -> String {
        "monitor:\(id)"
    }

    static func broadcast(for monitor: Monitor, statusChanged: Bool = true) async {
        let event = MonitorEvent(monitor: monitor.id, statusChanged: statusChanged)
        await vigiePubSub.broadcast(event, to: topic(monitor.organizationId))
        await vigiePubSub.broadcast(event, to: topic(monitor: monitor.id))
        // Its rail: a check that changed nothing leaves it as it is.
        if statusChanged {
            await NowRail.changed(monitor.organizationId)
        }
    }
}

extension MonitorHistory {
    var uptimeText: String {
        uptime.map { "\(($0 * 10).rounded() / 10)%" } ?? "—"
    }

    var downSince: Date? {
        checks.reversed().prefix { $0.status == "down" }.last?.createdAt
    }
}
