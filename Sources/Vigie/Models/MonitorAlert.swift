import Roost

/// One undelivered email or webhook, with its content as it was at the transition.
@Schema("monitor_alerts")
struct MonitorAlert {
    @ID var id: Int
    @ForeignKey var monitorId: UUID
    @Column var destination: String
    /// Webhook messages have only a body.
    @Column var subject: String?
    @Column var body: String
    /// The incident whose feed records the alert once it's delivered.
    @Column var incidentId: UUID?
}

extension MonitorAlert {
    static func deliverPending(
        for monitor: UUID? = nil, repo: any Repo, mailer: any MailDelivery, jobs: (any RoostJobQueue)?
    ) async throws {
        var pending = repo.query(MonitorAlert.self)
        if let monitor {
            pending = pending.where { $0.monitorId == monitor }
        }
        let ids = try await pending.orderBy(\.id, .asc).select(\.id).all()
        var firstFailure: (any Error)?
        for id in ids {
            do {
                let delivered: UUID? = try await repo.transaction { tx in
                    // A checker and the periodic retry may have seen the same pending row.
                    guard let alert = try await tx.query(Self.self).where({ $0.id == id }).lock(.update).first() else { return nil }
                    var delivered: UUID?
                    if let subject = alert.subject {
                        try await mailer.deliver(Email(to: alert.destination, from: "Vigie <alerts@vigie.local>",
                                                       subject: subject, body: alert.body))
                        // Only now does the feed say it was sent: in the transaction that dequeues it.
                        if let incident = alert.incidentId {
                            try await IncidentLog.write(.alertDelivered, body: "Mail delivered to \(alert.destination)", incident: incident, in: tx)
                            delivered = incident
                        }
                    } else {
                        guard let jobs else { return nil }
                        // The job writes the feed's entry once the webhook answers.
                        try await jobs.push(SendWebhookJob.self, parameters: .init(url: alert.destination, text: alert.body, incidentId: alert.incidentId))
                    }
                    // A crash between external acceptance and this commit can redeliver the alert.
                    try await tx.delete(Self.self, id: id)
                    return delivered
                }
                if let delivered {
                    await IncidentEvent.broadcast(delivered)
                }
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        if let firstFailure {
            throw firstFailure
        }
    }

    /// Queues the owner's email, and the webhook message when the monitor has a webhook and
    /// a job queue can send it. `deliverPending` sends them once `tx` commits.
    static func enqueue(
        for monitor: Monitor, incident: UUID? = nil, recipients: [String], webhooks: Bool, in tx: any Repo,
        subject: String, body: String, webhookText: String
    ) async throws {
        var alert = MonitorAlert()
        alert.monitorId = monitor.id
        alert.incidentId = incident
        alert.subject = subject
        alert.body = body

        for recipient in recipients {
            alert.destination = recipient
            _ = try await tx.insert(alert)
        }
        guard let webhook = monitor.webhookUrl, webhooks else { return }
        alert.destination = webhook
        alert.subject = nil
        alert.body = webhookText
        _ = try await tx.insert(alert)
    }
}

/// Also retries heartbeat alerts when a monitor stays down and no new check runs.
struct RetryMonitorAlertsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        try await MonitorAlert.deliverPending(repo: context.repo(), mailer: context.mailer, jobs: context.queue)
    }
}
