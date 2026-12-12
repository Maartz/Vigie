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
}

extension MonitorAlert {
    static func deliverPending(
        for monitor: UUID? = nil, repo: any Repo, mailer: any MailDelivery, jobs: (any RoostJobQueue)?
    ) async throws {
        var pending = repo.query(MonitorAlert.self)
        if let monitor { pending = pending.where { $0.monitorId == monitor } }
        let ids = try await pending.orderBy(\.id, .asc).select(\.id).all()
        var firstFailure: (any Error)?
        for id in ids {
            do {
                try await repo.transaction { tx in
                    // A checker and the periodic retry may have seen the same pending row.
                    guard let alert = try await tx.query(Self.self).where({ $0.id == id }).lock(.update).first() else { return }
                    if let subject = alert.subject {
                        try await mailer.deliver(Email(to: alert.destination, from: "Vigie <alerts@vigie.local>",
                                                       subject: subject, body: alert.body))
                    } else {
                        guard let jobs else { return }
                        try await jobs.push(SendWebhookJob.self, parameters: .init(url: alert.destination, text: alert.body))
                    }
                    // A crash between external acceptance and this commit can redeliver the alert.
                    try await tx.delete(Self.self, id: id)
                }
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        if let firstFailure { throw firstFailure }
    }
}

/// Also retries heartbeat alerts when a monitor stays down and no new check runs.
struct RetryMonitorAlertsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        try await MonitorAlert.deliverPending(repo: context.repo(), mailer: context.mailer, jobs: context.queue)
    }
}
