import Roost

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct CheckAllMonitorsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        for monitor in try await context.repo().query(Monitor.self).all() {
            try await context.queue.push(CheckMonitorJob.self, parameters: .init(monitorID: monitor.id))
        }
    }
}

struct CheckMonitorJob: RoostJob {
    struct Parameters: Codable, Sendable {
        let monitorID: UUID
    }

    static var timeout: Duration {
        .seconds(15)
    }

    func execute(parameters: Parameters, context: JobContext) async throws {
        let repo = context.repo()
        guard let monitor = try await repo.get(Monitor.self, id: parameters.monitorID) else { return }

        try await Self.record(await Self.ping(monitor.url), for: monitor, repo: repo, mailer: context.mailer ?? Mailer.delivery)
    }

    static func record(_ latency: Int?, for monitor: Monitor, repo: any Repo, mailer: any MailDelivery = Mailer.delivery) async throws {
        let status = latency == nil ? "down" : "up"
        _ = try await repo.update(Monitor.self, id: monitor.id, Changes<Monitor>()
            .setting(\.lastStatus, to: status)
            .setting(\.lastLatencyMs, to: latency)
            .setting(\.lastCheckedAt, to: Date()))

        var check = Check()
        check.monitorId = monitor.id
        check.status = status
        check.latencyMs = latency ?? nil

        _ = try await repo.insert(check)
        try await MonitorsContext.trackIncident(of: monitor, status: status, repo: repo)
        await vigiePubSub.broadcast(MonitorEvent.checked, to: MonitorEvent.topic(monitor.userId))

        guard status != monitor.lastStatus,
              let previous = monitor.lastStatus,
              let user = try await repo.get(User.self, id: monitor.userId) else { return }

        try await mailer.deliver(Email(
            to: user.email, from: "Vigie <alerts@vigie.local>", subject: "\(monitor.name) is \(status)", body: "\(monitor.url) went from \(previous) to \(status).\n\n\(Roost.url("/monitors"))"
        ))
    }

    static func ping(_ url: String) async -> Int? {
        guard let url = URL(string: url) else { return nil }
        let start = Date()
        let response = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)).1
        guard let status = (response as? HTTPURLResponse)?.statusCode, status < 400 else { return nil }
        return Int(Date().timeIntervalSince(start) * 1000)
    }
}

struct PruneChecksJob: RoostJob {
    struct Parameters: Codable, Sendable {}
    func execute(parameters _: Parameters, context: JobContext) async throws {
        try await Self.prune(context.repo())
    }

    static func prune(_ repo: any Repo) async throws {
        try await repo.executeRawSQL(#"DELETE FROM "checks" WHERE "created_at" < NOW() - INTERVAL '7 days'"#)
    }
}
