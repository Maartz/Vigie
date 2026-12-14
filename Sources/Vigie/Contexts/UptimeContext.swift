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
    /// An incident that opens, or whose monitor goes down again, waits for its escalation.
    func record(_ status: String, latency: Int? = nil, for monitor: Monitor) async throws {
        let id = monitor.id
        let webhooks = jobs != nil
        let (incident, escalation): (UUID?, Duration?) = try await repo.transaction { tx in
            let current = try await tx.query(Monitor.self).where { $0.id == id }.lock(.update).firstOrFail()
            // Archived while its check ran: nothing to record.
            guard !current.isArchived else { return (nil, nil) }
            _ = try await tx.update(Monitor.self, id: id, Changes<Monitor>()
                .setting(\.lastStatus, to: status)
                .setting(\.lastLatencyMs, to: latency)
                .setting(\.lastCheckedAt, to: Date()))

            var check = Check()
            check.monitorId = id
            check.status = status
            check.latencyMs = latency
            _ = try await tx.insert(check)
            let incident = try await Self.trackIncident(of: current, status: status, repo: tx)
            // Going down returns an incident only when it opens or goes down again.
            var escalation: Duration?
            if status == "down", let incident,
               let opened = try await tx.get(Incident.self, id: incident),
               let organization = try await tx.get(Organization.self, id: current.organizationId) {
                escalation = Escalation.delay(of: opened, in: organization)
            }

            guard let previous = current.lastStatus, previous != status else { return (incident, escalation) }
            let recipients = try await OrganizationsContext(repo: tx).responderEmails(of: current.organizationId)
            let link = try incident.map { "War room: \(try Roost.url("/incidents/\($0)"))" } ?? Roost.url("/monitors")

            try await MonitorAlert.enqueue(
                for: current, incident: incident, recipients: recipients, webhooks: webhooks, in: tx,
                subject: "\(current.name) is \(status)",
                body: "\(current.name) (\(current.target)) went from \(previous) to \(status).\n\n\(link)",
                webhookText: "\(current.name) is \(status): \(current.target)"
            )
            return (incident, escalation)
        }
        await MonitorEvent.broadcast(for: monitor)
        if let incident {
            await IncidentEvent.broadcast(incident)
        }
        // Pushed once the incident is committed, for a job without delay to see it; and
        // before sending, so that an alert that fails doesn't lose the escalation.
        var escalationFailure: (any Error)?
        if let incident, let escalation, let jobs {
            do {
                try await Escalation.schedule(incident, after: escalation, on: jobs)
            } catch {
                escalationFailure = error
            }
        }
        try await MonitorAlert.deliverPending(for: id, repo: repo, mailer: mailer, jobs: jobs)
        if let escalationFailure {
            throw escalationFailure
        }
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

    /// Opens the monitor's incident when it goes down, or reopens the one it recovered from
    /// within the hour, if nobody closed it; marks it recovered when the monitor answers
    /// again. Each step writes its entry, signed by Vigie. Returns the incident it changed.
    private static func trackIncident(of monitor: Monitor, status: String, repo: any Repo) async throws -> UUID? {
        let now = Date.now
        let monitorId = monitor.id
        if status == "down", monitor.lastStatus != "down" {
            let relapse = try await repo.query(Incident.self)
                .where { $0.monitorId == monitorId && $0.closedAt.isNull() }
                .orderBy(\.startedAt, .desc)
                .first()
                .flatMap { incident in
                    incident.endedAt.map { now.timeIntervalSince($0) < Incident.relapseWindow } == true ? incident : nil
                }
            if let relapse {
                _ = try await repo.update(Incident.self, id: relapse.id, Changes<Incident>().setting(\.endedAt, to: nil))
                try await IncidentLog.write(.downAgain, incident: relapse.id, in: repo)
                return relapse.id
            }
            var incident = Incident()
            incident.monitorId = monitorId
            incident.startedAt = now
            let opened = try await repo.insert(incident)
            try await IncidentLog.write(.opened, incident: opened.id, in: repo)
            return opened.id
        } else if status == "up", monitor.lastStatus == "down" {
            // An incident closed without recovery stays as its responder left it.
            let open = try await repo.query(Incident.self)
                .where { $0.monitorId == monitorId && $0.endedAt.isNull() && $0.closedAt.isNull() }
                .all()
            for incident in open {
                _ = try await repo.update(Incident.self, id: incident.id, Changes<Incident>().setting(\.endedAt, to: now))
                try await IncidentLog.write(.recovered, incident: incident.id, in: repo)
            }
            return open.last?.id
        }
        return nil
    }
}
