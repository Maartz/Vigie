import Roost

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct CheckAllMonitorsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        let uptime = UptimeContext(context)
        for monitor in try await uptime.repo.query(Monitor.self).where({ $0.archivedAt.isNull() }).all() {
            if !monitor.isHeartbeat {
                try await context.queue.push(CheckMonitorJob.self, parameters: .init(monitorID: monitor.id))
            } else if monitor.missedPing(at: .now) {
                try await uptime.record("down", for: monitor)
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
        let uptime = UptimeContext(context)
        // A monitor archived since the job was queued isn't checked.
        guard let monitor = try await uptime.repo.get(Monitor.self, id: parameters.monitorID), !monitor.isArchived else { return }
        let latency = await Self.ping(monitor.url)
        try await uptime.record(latency == nil ? "down" : "up", latency: latency, for: monitor)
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
        /// The incident whose feed records the delivery. Absent from jobs queued before the war room.
        var incidentId: UUID? = nil
    }

    static var retryStrategy: RetryStrategy {
        .exponentialJitter(maxAttempts: 5)
    }

    static var timeout: Duration {
        .seconds(15)
    }

    func execute(parameters: Parameters, context: JobContext) async throws {
        guard let url = URL(string: parameters.url) else { return }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Self.payload(parameters.text, for: url))

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        guard let incident = parameters.incidentId else { return }
        // Only the host: a webhook's path often holds its secret. An entry that can't be
        // written doesn't send the webhook again.
        try? await IncidentLog.write(.alertDelivered, body: "Webhook delivered to \(url.host ?? "its host")", incident: incident, in: context.repo())
        await IncidentEvent.broadcast(incident)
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
