import Roost

/// Domain operations depend on a repository, including a transaction repository in tests.
struct MonitorsContext: ResourceContext {
    static let permitted = Monitor.editable
    let monitors: ScopedRepo<Monitor, UUID>

    init(repo: any Repo, userId: UUID) {
        monitors = repo.scoped(\Monitor.userId, to: userId)
    }

    init(_ conn: Connection) throws {
        guard let userId = conn.authenticatedUserID.flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.unauthorized, message: "Sign in first")
        }
        self.init(repo: conn.repo(), userId: userId)
    }

    func list() async throws -> [Monitor] {
        try await monitors.query().orderBy(\.createdAt, .asc).all()
    }

    func get(_ id: UUID) async throws -> Monitor {
        try await monitors.get(id)
    }

    func create(_ changes: Changes<Monitor>) async throws -> Monitor {
        try await monitors.insert(Monitor.validate(changes.setting(\.pingToken, to: Monitor.newPingToken())))
    }

    func update(_ id: UUID, with changes: Changes<Monitor>) async throws -> Monitor {
        try await monitors.update(id, Monitor.validate(changes))
    }

    func delete(_ id: UUID) async throws {
        try await monitors.delete(id)
    }

    func incidents(of monitor: Monitor, limit: Int = 10) async throws -> [Incident] {
        try await monitors.repo.query(Incident.self)
            .where { $0.monitorId == monitor.id }
            .orderBy(\.startedAt, .desc)
            .limit(limit)
            .all()
    }

    static func ping(token: String, repo: any Repo, mailer: any MailDelivery, jobs: any RoostJobQueue) async throws -> Monitor? {
        let monitor = try await repo.query(Monitor.self).where { $0.pingToken == token }.all().first
        guard let monitor, monitor.isHeartbeat else { return nil }
        try await CheckMonitorJob.record("up", for: monitor, repo: repo, mailer: mailer, jobs: jobs)
        return monitor
    }

    func checks(of monitor: Monitor, since date: Date) async throws -> [Check] {
        try await monitors.repo.query(Check.self)
            .where { $0.monitorId == monitor.id && $0.createdAt >= date }
            .orderBy(\.createdAt, .asc)
            .all()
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

    static func topic(_ userId: UUID) -> String {
        "monitors:\(userId)"
    }
}

extension MonitorsContext {
    static func badgeHistory(of id: UUID, repo: any Repo, since date: Date) async throws -> MonitorHistory {
        let monitor = try await repo.getOrFail(Monitor.self, id: id)
        let checks = try await repo.query(Check.self)
            .where { $0.monitorId == id && $0.createdAt >= date }
            .all()

        return MonitorHistory(monitor: monitor, checks: checks)
    }

    static func trackIncident(of monitor: Monitor, status: String, repo: any Repo) async throws {
        if status == "down", monitor.lastStatus != "down" {
            var incident = Incident()
            incident.monitorId = monitor.id
            incident.startedAt = .now
            _ = try await repo.insert(incident)
        } else if status == "up", monitor.lastStatus == "down" {
            let open = try await repo.query(Incident.self)
                .where { $0.monitorId == monitor.id && $0.endedAt.isNull() }
                .all()
            for incident in open {
                _ = try await repo.update(Incident.self, id: incident.id, Changes<Incident>().setting(\.endedAt, to: .now))
            }
        }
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
