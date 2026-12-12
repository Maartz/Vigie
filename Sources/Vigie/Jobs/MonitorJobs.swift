import Roost

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct CheckAllMonitorsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        let repo = context.repo()
        for monitor in try await repo.query(Monitor.self).all() {
            if !monitor.isHeartbeat {
                try await context.queue.push(CheckMonitorJob.self, parameters: .init(monitorID: monitor.id))
            } else if monitor.missedPing(at: .now) {
                try await CheckMonitorJob.record("down", for: monitor, repo: repo, mailer: context.mailer, jobs: context.queue)
            }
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

        let latency = await Self.ping(monitor.url)

        try await Self.record(
            latency == nil ? "down" : "up",
            latency: latency,
            for: monitor,
            repo: repo,
            mailer: context.mailer,
            jobs: context.queue
        )
    }

    static func record(
        _ status: String, latency: Int? = nil, for monitor: Monitor, repo: any Repo, mailer: any MailDelivery = Mailer.delivery, jobs: (any RoostJobQueue)? = nil
    ) async throws {
        let id = monitor.id
        try await repo.transaction { tx in
            let current = try await tx.query(Monitor.self).where { $0.id == id }.lock(.update).firstOrFail()
            _ = try await tx.update(Monitor.self, id: id, Changes<Monitor>()
                .setting(\.lastStatus, to: status)
                .setting(\.lastLatencyMs, to: latency)
                .setting(\.lastCheckedAt, to: Date()))

            var check = Check()
            check.monitorId = id
            check.status = status
            check.latencyMs = latency
            _ = try await tx.insert(check)
            try await MonitorsContext.trackIncident(of: current, status: status, repo: tx)

            guard let previous = current.lastStatus, previous != status,
                  let owner = try await tx.get(User.self, id: current.userId) else { return }
            var alert = MonitorAlert()
            alert.monitorId = id
            alert.destination = owner.email
            alert.subject = "\(current.name) is \(status)"
            alert.body = try "\(current.name) (\(current.target)) went from \(previous) to \(status).\n\n\(Roost.url("/monitors"))"
            _ = try await tx.insert(alert)

            if let webhook = current.webhookUrl, jobs != nil {
                alert.destination = webhook
                alert.subject = nil
                alert.body = "\(current.name) is \(status): \(current.target)"
                _ = try await tx.insert(alert)
            }
        }
        await vigiePubSub.broadcast(MonitorEvent.checked, to: MonitorEvent.topic(monitor.userId))
        try await MonitorAlert.deliverPending(for: id, repo: repo, mailer: mailer, jobs: jobs)
    }

    static func ping(_ url: String) async -> Int? {
        guard let url = URL(string: url) else { return nil }
        let start = Date()
        let response = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)).1
        guard let status = (response as? HTTPURLResponse)?.statusCode, status < 400 else { return nil }
        return Int(Date().timeIntervalSince(start) * 1000)
    }
}

struct SendWebhookJob: RoostJob {
    struct Parameters: Codable, Sendable {
        let url: String
        let text: String
    }

    static var retryStrategy: RetryStrategy {
        .exponentialJitter(maxAttempts: 5)
    }

    static var timeout: Duration {
        .seconds(15)
    }

    func execute(parameters: Parameters, context _: JobContext) async throws {
        guard let url = URL(string: parameters.url) else { return }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Self.payload(parameters.text, for: url))

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
            throw URLError(.badServerResponse)
        }
    }

    static func payload(_ text: String, for url: URL) -> [String: String] {
        let host = url.host ?? ""
        let discord = ["discord.com", "discordapp.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        return [discord ? "content" : "text": text]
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
