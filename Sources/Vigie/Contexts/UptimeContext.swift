import Roost

struct UptimeContext {
    let repo: any Repo
    let mailer: any MailDelivery

    /// Without a queue, webhook alerts wait in `monitor_alerts`.
    let jobs: (any RoostJobQueue)?

    init(repo: any Repo, mailer: any MailDelivery = Mailer.delivery, jobs: (any RoostJobQueue)? = nil) {
        self.repo = repo
        self.mailer = mailer
        self.jobs = jobs
    }

    init(_ context: JobContext) {
        self.init(repo: context.repo(), mailer: context.mailer, jobs: context.queue)
    }

    init(_ conn: Connection) {
        self.init(repo: conn.repo(), mailer: conn.mailer, jobs: conn.jobs)
    }

    /// Records a check: the monitor's last status, the check, the incident, and the
    /// alerts of a status change, in one transaction; then tells open pages and sends.
    func record(_ status: String, latency: Int? = nil, for monitor: Monitor) async throws {
        let id = monitor.id
        let webhooks = jobs != nil
        try await repo.transaction { tx in
            let current = try await tx.query(Monitor.self).where { $0.id == id }.lock(.update).firstOrFail()
            // Archived while its check ran: nothing to record.
            guard !current.isArchived else { return }
            _ = try await tx.update(Monitor.self, id: id, Changes<Monitor>()
                .setting(\.lastStatus, to: status)
                .setting(\.lastLatencyMs, to: latency)
                .setting(\.lastCheckedAt, to: Date()))

            var check = Check()
            check.monitorId = id
            check.status = status
            check.latencyMs = latency
            _ = try await tx.insert(check)
            try await Self.trackIncident(of: current, status: status, repo: tx)

            guard let previous = current.lastStatus, previous != status else { return }
            let recipients = try await OrganizationsContext(repo: tx).responderEmails(of: current.organizationId)

            try await MonitorAlert.enqueue(
                for: current, recipients: recipients, webhooks: webhooks, in: tx,
                subject: "\(current.name) is \(status)",
                body: "\(current.name) (\(current.target)) went from \(previous) to \(status).\n\n\(Roost.url("/monitors"))",
                webhookText: "\(current.name) is \(status): \(current.target)"
            )
        }
        await MonitorEvent.broadcast(for: monitor)
        try await MonitorAlert.deliverPending(for: id, repo: repo, mailer: mailer, jobs: jobs)
    }

    /// A cron job's ping: the heartbeat with this token is up. Nil when no heartbeat has it.
    func ping(token: String) async throws -> Monitor? {
        let monitor = try await repo.query(Monitor.self).where { $0.pingToken == token }.all().first
        guard let monitor, monitor.isHeartbeat, !monitor.isArchived else { return nil }
        try await record("up", for: monitor)
        return monitor
    }

    /// The public badge's data: the monitor and its checks since `date`.
    func badgeHistory(of id: UUID, since date: Date) async throws -> MonitorHistory {
        let monitor = try await repo.getOrFail(Monitor.self, id: id)
        let checks = try await repo.query(Check.self)
            .where { $0.monitorId == id && $0.createdAt >= date }
            .all()
        return MonitorHistory(monitor: monitor, checks: checks)
    }

    private static func trackIncident(of monitor: Monitor, status: String, repo: any Repo) async throws {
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
