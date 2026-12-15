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
        try await self.init(conn, monitor: conn.param("id", as: UUID.self))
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
        try await monitors.query().where { $0.archivedAt.isNotNull() }.orderBy(\.archivedAt, .desc).orderBy(\.id, .asc).all()
    }

    func archivedCount() async throws -> Int {
        try await monitors.query().where { $0.archivedAt.isNotNull() }.count()
    }

    /// A page of the archived monitors, the last archived first, each with who archived
    /// it and why.
    func archived(page number: Int) async throws -> (rows: [ArchivedMonitor], pagination: Pagination) {
        let (archived, pagination) = try await monitors.query()
            .where { $0.archivedAt.isNotNull() }
            .orderBy(\.archivedAt, .desc)
            .orderBy(\.id, .asc)
            .paginate(number, size: Self.pageSize)
        guard let organizationId = archived.first?.organizationId else { return ([], pagination) }
        // Vigie writes ids in capitals; SQL, such as the demo's seed, in small letters.
        let subjects = archived.flatMap { [$0.id.uuidString, $0.id.uuidString.lowercased()] }
        let events = try await monitors.repo.query(AuditEvent.self)
            .where { $0.organizationId == organizationId && $0.action == "monitor.archived" && $0.subjectId.in(subjects) }
            .orderBy(\.id, .asc)
            .all()
        // The last archival of each, should one ever be recorded twice.
        let byMonitor = Dictionary(events.map { ($0.subjectId.uppercased(), $0) }, uniquingKeysWith: { _, last in last })
        return (archived.map { ArchivedMonitor(monitor: $0, archival: byMonitor[$0.id.uuidString]) }, pagination)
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
        let subjects = [monitor.id.uuidString, monitor.id.uuidString.lowercased()]
        return try await monitors.repo.query(AuditEvent.self)
            .where { $0.organizationId == monitor.organizationId && $0.subjectId.in(subjects) && $0.action == "monitor.archived" }
            .orderBy(\.id, .desc)
            .first()
    }

    /// Who has an incident: "You", their email, or nil while nobody took it.
    func owner(of incident: Incident?) async throws -> String? {
        guard let id = incident?.assigneeId else { return nil }
        if id == member?.user.id { return "You" }
        return try await monitors.repo.get(User.self, id: id)?.displayName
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

    /// How many up monitors a page of the list shows.
    static let pageSize = 25
    /// How many up monitors stay in sight while the others fold.
    static let foldedUp = 3

    /// The list, by state, with each monitor's checks since `date`: all those down, in
    /// maintenance and not checked yet, then a page of those up, by name. While something
    /// is down and `foldUp`, only the up monitors that failed most recently show, unless
    /// they all fit or the reader refined the list. A filter's search and kind narrow every
    /// group, and its order sorts each; its state is for the page to show.
    func board(matching filter: MonitorFilter = MonitorFilter(), upPage number: Int, foldUp: Bool, since date: Date) async throws -> MonitorBoard {
        let all = monitors.query().where { $0.archivedAt.isNull() }
        var watched = all
        if !filter.search.isEmpty {
            let search = filter.search
            watched = watched.where { $0.name.iContains(search) || $0.url.iContains(search) }
        }
        if let kind = filter.kind {
            watched = watched.where { $0.kind == kind }
        }
        let downQuery = watched.where { $0.lastStatus == "down" }
        let down = try await filter.sort == .urgency
            ? downQuery.orderBy(\.createdAt, .asc).orderBy(\.name, .asc).all()
            : Self.ordered(downQuery, by: filter.sort).all()
        let maintenance = try await Self.ordered(watched.where { $0.lastStatus == Check.maintenance }, by: filter.sort).all()
        let pending = try await Self.ordered(watched.where { $0.lastStatus.isNull() }, by: filter.sort).all()
        let upQuery = watched.where { $0.lastStatus == "up" }

        var board = MonitorBoard()
        board.upCount = try await upQuery.count()
        board.folded = foldUp && !filter.isRefined && !down.isEmpty && board.upCount > Self.foldedUp
        var up: [Monitor] = []
        if board.folded {
            up = try await failedLast(upQuery, since: date)
        } else {
            (up, board.upPagination) = try await Self.ordered(upQuery, by: filter.sort).paginate(number, size: Self.pageSize)
        }

        let histories = try await histories(of: down + maintenance + pending + up, since: date)
        board.down = Array(histories[..<down.count])
        board.maintenance = Array(histories[down.count ..< down.count + maintenance.count])
        board.pending = Array(histories[(down.count + maintenance.count) ..< (down.count + maintenance.count + pending.count)])
        board.up = Array(histories.suffix(up.count))

        if !maintenance.isEmpty {
            let now = Date.now
            let windows = try await monitors.repo.query(MaintenanceWindow.self)
                .where { $0.monitorId.in(maintenance.map(\.id)) && $0.startsAt <= now && $0.endsAt > now }
                .all()
            for window in windows {
                board.maintenanceEnds[window.monitorId] = max(board.maintenanceEnds[window.monitorId] ?? window.endsAt, window.endsAt)
            }
        }
        let latencies = try await upQuery.select { $0.lastLatencyMs }.all().compactMap(\.self).sorted()
        board.medianLatency = latencies.isEmpty ? nil : latencies[latencies.count / 2]
        board.fleetTotal = filter.narrows ? try await all.count() : board.total
        return board
    }

    /// A group's monitors in the reader's order; ties go by name.
    private static func ordered(_ query: Query<Monitor>, by sort: MonitorFilter.Sort) -> Query<Monitor> {
        switch sort {
        case .urgency, .name:
            query.orderBy(\.name, .asc).orderBy(\.id, .asc)
        case .slowest:
            // Those that never answered last.
            query.orderBy(sql: { "\($0.lastLatencyMs) IS NULL" }).orderBy(\.lastLatencyMs, .desc).orderBy(\.name, .asc).orderBy(\.id, .asc)
        case .newest:
            query.orderBy(\.createdAt, .desc).orderBy(\.id, .asc)
        }
    }

    /// The up monitors whose last failure is the most recent, then the others by name.
    private func failedLast(_ upQuery: Query<Monitor>, since date: Date) async throws -> [Monitor] {
        let ids = try await upQuery.select(\.id).all()
        guard !ids.isEmpty else { return [] }
        let failures = try await monitors.repo.query(Check.self)
            .where { $0.monitorId.in(ids) && $0.status == "down" && $0.createdAt >= date }
            .orderBy(\.createdAt, .desc)
            .limit(500)
            .all()
        var chosen: [UUID] = []
        for check in failures where !chosen.contains(check.monitorId) {
            chosen.append(check.monitorId)
            if chosen.count == Self.foldedUp { break }
        }
        var shown = try await upQuery.where { $0.id.in(chosen) }.all()
            .sorted { (chosen.firstIndex(of: $0.id) ?? 0) < (chosen.firstIndex(of: $1.id) ?? 0) }
        if shown.count < Self.foldedUp {
            let others = try await upQuery.orderBy(\.name, .asc).limit(Self.foldedUp + chosen.count).all()
            shown += others.filter { !chosen.contains($0.id) }.prefix(Self.foldedUp - shown.count)
        }
        return shown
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
    static let editable = Permitted<Monitor>(\.name, \.url, \.webhookUrl, \.kind, \.periodMinutes, \.onStatusPage, \.publicName)

    static let publicNameLimit = 80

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
            .custom(\.publicName) { name in
                (name?.count ?? 0) > publicNameLimit ? "Keep the public name under \(publicNameLimit) characters" : nil
            },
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
/// The monitors list, by state.
struct MonitorBoard: Sendable {
    var down: [MonitorHistory] = []
    var maintenance: [MonitorHistory] = []
    /// Never checked yet.
    var pending: [MonitorHistory] = []
    /// The up monitors in sight: a page of them, or, folded, those that failed last.
    var up: [MonitorHistory] = []
    var upCount = 0
    /// Every monitor Vigie checks, matching the filter or not.
    var fleetTotal = 0
    /// While something is down, the up monitors fold behind "N more up".
    var folded = false
    /// The page of up monitors, when they don't fold.
    var upPagination = Pagination(size: MonitorsContext.pageSize)
    /// When each monitor's maintenance window ends.
    var maintenanceEnds: [UUID: Date] = [:]
    /// The up monitors' median latency, in milliseconds.
    var medianLatency: Int?

    var total: Int {
        down.count + maintenance.count + pending.count + upCount
    }

    var rows: [MonitorHistory] {
        down + maintenance + pending + up
    }
}

/// An archived monitor, with the audit event of its archival: who, when and why.
struct ArchivedMonitor: Sendable {
    let monitor: Monitor
    let archival: AuditEvent?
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
