import Roost

/// One undelivered email, webhook or text, with its content as it was at the transition.
@Schema("monitor_alerts")
struct MonitorAlert {
    enum Channel: String, DatabaseValue, CaseIterable, Codable {
        case email, webhook, sms
    }

    @ID var id: Int
    @ForeignKey var monitorId: UUID
    @Column var channel: Channel = .email
    /// An email address, a webhook's URL, or a phone number.
    @Column var destination: String
    /// Only emails have one.
    @Column var subject: String?
    @Column var body: String
    /// The incident whose feed records the alert once it's delivered.
    @Column var incidentId: UUID?
    /// Whom a text goes to, for the feed and the page it leaves.
    @Column var userId: UUID?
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
                    switch alert.channel {
                    case .email:
                        try await mailer.deliver(Email(to: alert.destination, from: MailSender.named("Vigie"),
                                                       subject: alert.subject ?? "", body: alert.body))
                        // Only now does the feed say it was sent: in the transaction that dequeues it.
                        if let incident = alert.incidentId {
                            try await IncidentLog.write(.alertDelivered, body: "Mail delivered to \(alert.destination)", incident: incident, in: tx)
                            delivered = incident
                        }
                    case .webhook:
                        guard let jobs else { return nil }
                        // The job writes the feed's entry once the webhook answers.
                        try await jobs.push(SendWebhookJob.self, parameters: .init(url: alert.destination, text: alert.body, incidentId: alert.incidentId))
                    case .sms:
                        let monitor = try await tx.getOrFail(Monitor.self, id: alert.monitorId)
                        guard let sender = try await Texts.sender(for: monitor.organizationId, repo: tx) else {
                            // Twilio was disconnected since: the text goes nowhere, and the feed says so.
                            if let incident = alert.incidentId {
                                try await IncidentLog.write(.note, body: "Couldn't text \(alert.destination): texts aren't set up.", incident: incident, in: tx)
                                delivered = incident
                            }
                            break
                        }
                        try await sender.send(to: alert.destination, body: alert.body)
                        if let incident = alert.incidentId, let userId = alert.userId {
                            var page = Page()
                            page.incidentId = incident
                            page.userId = userId
                            page.phone = alert.destination
                            _ = try await tx.insert(page)
                            let name = try await tx.get(User.self, id: userId)?.displayName ?? alert.destination
                            try await IncidentLog.write(.alertDelivered, body: "Texted \(name) at \(alert.destination)", incident: incident, in: tx)
                            delivered = incident
                        }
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

    /// Queues the emails, a text to each of `texts` saying `textBody`, and the webhook
    /// message when the monitor has a webhook and a job queue can send it. `deliverPending`
    /// sends them once `tx` commits.
    static func enqueue(
        for monitor: Monitor, incident: UUID? = nil, recipients: [String], webhooks: Bool, in tx: any Repo,
        subject: String, body: String, webhookText: String,
        texts: [(user: UUID, phone: String)] = [], textBody: String? = nil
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
        if let textBody, !texts.isEmpty, try await Texts.sender(for: monitor.organizationId, repo: tx) == nil {
            // In production without Twilio: the mail goes alone, and the feed says why.
            if let incident {
                try await IncidentLog.write(.note, body: "Texts aren't set up: the page went by mail only.", incident: incident, in: tx)
            }
        } else if let textBody {
            alert.channel = .sms
            alert.subject = nil
            alert.body = textBody
            for text in texts {
                alert.destination = text.phone
                alert.userId = text.user
                _ = try await tx.insert(alert)
            }
            alert.userId = nil
        }
        guard let webhook = monitor.webhookUrl, webhooks else { return }
        alert.channel = .webhook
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
