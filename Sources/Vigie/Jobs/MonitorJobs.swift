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
            } else if try await uptime.missedPing(monitor) {
                let silence = Date.now.timeIntervalSince(monitor.lastCheckedAt ?? monitor.createdAt)
                try await uptime.record("down", failure: "No ping for \(silence.spoken)", for: monitor)
            }
        }
        // Only once the round went out: a failure above throws before it.
        await Heartbeat.beat(Heartbeat.configured)
    }
}

struct CheckMonitorJob: RoostJob {
    struct Parameters: Codable, Sendable {
        let monitorID: UUID
        /// How many times this check came again for a failure just after a maintenance
        /// window: 0 for the check at the window's end. Absent from the minute's round,
        /// which leaves the rechecks to that one chain.
        var rechecks: Int? = nil
        /// Set on the check that confirms a first failure.
        var confirming: Bool? = nil
    }

    /// What a request to the site gave.
    enum Ping: Equatable, Sendable {
        case answered(latency: Int)
        /// Why, in a few words: "Timeout after 10 s", "HTTP 503".
        case failed(String)
    }

    /// How long a request may take before the check fails.
    static let requestTimeout: TimeInterval = 10
    /// How soon Vigie checks again a site that answered and then failed, before it says so:
    /// one failure can be a blip.
    static let confirmation: Duration = .seconds(20)

    static var timeout: Duration {
        .seconds(15)
    }

    func execute(parameters: Parameters, context: JobContext) async throws {
        let uptime = UptimeContext(context)
        // A monitor archived since the job was queued isn't checked.
        guard let monitor = try await uptime.repo.get(Monitor.self, id: parameters.monitorID), !monitor.isArchived else { return }
        let ping = await Self.ping(monitor.url)
        // A site that answered fails once: nothing is recorded until a second check says so.
        if case .failed = ping, monitor.lastStatus == "up", parameters.confirming != true {
            try await context.queue.push(
                Self.self, parameters: .init(monitorID: monitor.id, confirming: true),
                options: JobOptions(delay: Self.confirmation)
            )
            return
        }
        let waiting = switch ping {
        case let .answered(latency): try await uptime.record("up", latency: latency, for: monitor)
        case let .failed(failure): try await uptime.record("down", failure: failure, for: monitor)
        }
        // Just after a window, a failure isn't news yet: check again soon, a few times.
        if waiting, let rechecks = parameters.rechecks, rechecks < MaintenanceContext.rechecks {
            try await context.queue.push(
                Self.self, parameters: .init(monitorID: monitor.id, rechecks: rechecks + 1),
                options: JobOptions(delay: MaintenanceContext.recheck)
            )
        }
    }

    static func ping(_ url: String) async -> Ping {
        guard let url = URL(string: url), url.scheme != nil else { return .failed("Invalid URL") }
        let start = Date()
        do {
            let response = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: requestTimeout)).1
            guard let status = (response as? HTTPURLResponse)?.statusCode else { return .failed("Bad response") }
            guard status < 400 else { return .failed("HTTP \(status)") }
            return .answered(latency: Int(Date().timeIntervalSince(start) * 1000))
        } catch {
            return .failed(failure(error))
        }
    }

    /// A request's error in a few words, for the list, the alert and the incident.
    static func failure(_ error: any Error) -> String {
        guard let error = error as? URLError else { return "Request failed" }
        switch error.code {
        case .timedOut: return "Timeout after \(Int(requestTimeout)) s"
        case .cannotFindHost, .dnsLookupFailed: return "Host not found"
        case .cannotConnectToHost: return "Connection refused"
        case .networkConnectionLost: return "Connection lost"
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot:
            return "Certificate rejected"
        case .secureConnectionFailed, .clientCertificateRejected, .clientCertificateRequired: return "TLS failed"
        case .httpTooManyRedirects, .redirectToNonExistentLocation: return "Too many redirects"
        case .badURL, .unsupportedURL: return "Invalid URL"
        case .badServerResponse, .cannotParseResponse, .zeroByteResource: return "Bad response"
        case .notConnectedToInternet: return "Vigie is offline"
        default: return "Request failed (\(error.code.rawValue))"
        }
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

        let response: URLResponse
        do {
            (_, response) = try await URLSession.shared.data(for: request)
        } catch {
            // A URLError's description holds the whole URL, and a webhook's path its secret:
            // the queue logs this error, so it names only the host.
            throw WebhookFailure(host: url.host ?? "its host", reason: CheckMonitorJob.failure(error))
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
            throw WebhookFailure(host: url.host ?? "its host", reason: "Bad response")
        }
        guard let incident = parameters.incidentId else { return }
        // Only the host: a webhook's path often holds its secret. An entry that can't be
        // written doesn't send the webhook again.
        try? await IncidentLog.write(.alertDelivered, body: "Webhook delivered to \(url.host ?? "its host")", incident: incident, in: context.repo())
        await IncidentEvent.broadcast(incident)
    }

    /// Why a webhook failed, without its URL's path.
    struct WebhookFailure: Error, CustomStringConvertible {
        let host: String
        let reason: String

        var description: String {
            "Webhook to \(host) failed: \(reason)"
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
