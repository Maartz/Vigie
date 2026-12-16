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

    /// Whether a heartbeat missed its ping. After a maintenance window its deadline counts
    /// from the window's end: a job paused for a deploy gets a full period to ping again.
    /// A miss already recorded during a window that still runs isn't a new one.
    func missedPing(_ monitor: Monitor, at now: Date = .now) async throws -> Bool {
        guard monitor.missedPing(at: now) else { return false }
        guard monitor.lastStatus == Check.maintenance else { return true }
        if try await MaintenanceContext.active(for: monitor.id, at: now, in: repo) != nil { return false }
        guard let end = try await MaintenanceContext.lastEnd(for: monitor.id, at: now, in: repo) else { return true }
        return monitor.missedPing(at: now, after: end)
    }

    /// Records a check: the monitor's last status, the check, the incident, and the
    /// alerts of a status change, in one transaction; then tells open pages and sends.
    /// An incident that opens, or whose monitor goes down again, waits for its escalation.
    ///
    /// During a maintenance window the monitor shows `maintenance`, a failed check is
    /// recorded as `maintenance`, and nothing opens or alerts. An answer still recovers an
    /// open incident, without a mail. After the window, the first check alerts as a change
    /// would, unless the site simply answers again. A failure in the first two minutes
    /// after it (`MaintenanceContext.settle`) waits too: the site may still be starting.
    /// Returns true then, for `CheckMonitorJob` to check again sooner.
    @discardableResult
    func record(_ status: String, latency: Int? = nil, failure: String? = nil, for monitor: Monitor) async throws -> Bool {
        let id = monitor.id
        let webhooks = jobs != nil
        let (incident, escalation, settling, statusChanged): (UUID?, Duration?, Bool, Bool) = try await repo.transaction { tx in
            let current = try await tx.query(Monitor.self).where { $0.id == id }.lock(.update).firstOrFail()
            // Archived while its check ran: nothing to record.
            guard !current.isArchived else { return (nil, nil, false, false) }
            let maintenance = try await MaintenanceContext.active(for: id, in: tx) != nil
            var settling = false
            if !maintenance, status == "down", current.lastStatus == Check.maintenance {
                settling = try await MaintenanceContext.settling(for: id, in: tx) != nil
            }
            let quiet = maintenance || settling
            let changed = current.lastStatus != (quiet ? Check.maintenance : status)
            var changes = Changes<Monitor>()
                .setting(\.lastStatus, to: quiet ? Check.maintenance : status)
                .setting(\.lastLatencyMs, to: latency)
                .setting(\.lastFailure, to: status == "down" ? failure : nil)
            // A heartbeat's last check is its last ping: a missed one leaves it.
            if !current.isHeartbeat || status == "up" {
                changes = changes.setting(\.lastCheckedAt, to: Date())
            }
            _ = try await tx.update(Monitor.self, id: id, changes)

            var check = Check()
            check.monitorId = id
            check.status = quiet && status == "down" ? Check.maintenance : status
            check.latencyMs = latency
            check.failure = status == "down" ? failure : nil
            _ = try await tx.insert(check)
            if quiet {
                return (status == "up" ? try await Self.trackIncident(of: current, status: status, repo: tx) : nil, nil, settling, changed)
            }
            let incident = try await Self.trackIncident(of: current, status: status, failure: failure, repo: tx)
            // Going down returns an incident only when it opens or goes down again.
            var escalation: Duration?
            if status == "down", let incident,
               let opened = try await tx.get(Incident.self, id: incident),
               let organization = try await tx.get(Organization.self, id: current.organizationId) {
                escalation = Escalation.delay(of: opened, in: organization)
            }

            guard let previous = current.lastStatus, previous != status else { return (incident, escalation, false, changed) }
            let afterMaintenance = previous == Check.maintenance
            // A window that ends on a site that answers is no news, unless an incident recovered.
            if afterMaintenance, status == "up", incident == nil { return (incident, escalation, false, changed) }
            let (recipients, texts, textBody) = try await Self.page(
                about: current, status: status, failure: failure, incident: incident, in: tx
            )
            let link = try incident.map { "War room: \(try Roost.url("/incidents/\($0)"))" } ?? Roost.url("/monitors")
            let change = afterMaintenance ? "is \(status) after its maintenance window" : "went from \(previous) to \(status)"
            // Why it's down, or how long it was.
            var detail: (line: String, note: String)?
            if status == "down", let failure {
                detail = ("Reason: \(failure).", failure)
            } else if status == "up", previous == "down", let incident,
                      let outage = IncidentLog.outages(in: try await IncidentLog.entries(of: incident, in: tx)).last {
                let spoken = outage.duration.spoken
                detail = ("Down for \(spoken).", "down for \(spoken)")
            }

            try await MonitorAlert.enqueue(
                for: current, incident: incident, recipients: recipients, webhooks: webhooks, in: tx,
                subject: "\(current.name) is \(status)",
                body: "\(current.name) (\(current.target)) \(change).\n" + (detail.map { "\($0.line)\n" } ?? "") + "\n\(link)",
                webhookText: "\(current.name) is \(status): \(current.target)" + (detail.map { " (\($0.note))" } ?? ""),
                texts: texts, textBody: textBody
            )
            return (incident, escalation, false, changed)
        }
        await MonitorEvent.broadcast(for: monitor, statusChanged: statusChanged)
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
        return settling
    }

    /// Who hears of a status change. With someone on call who can be paged: going down
    /// mails and texts them, coming back mails them and whoever has the incident. Otherwise
    /// every responder gets the mail, as without a rotation, and the feed says who couldn't
    /// be paged.
    private static func page(
        about monitor: Monitor, status: String, failure: String?, incident: UUID?, in tx: any Repo
    ) async throws -> (recipients: [String], texts: [(user: UUID, phone: String)], textBody: String?) {
        switch try await OnCallContext(organizationId: monitor.organizationId, repo: tx).paging() {
        case let .onCall(user):
            var recipients = [user.email]
            if status == "up", let incident, let assigneeId = try await tx.get(Incident.self, id: incident)?.assigneeId,
               assigneeId != user.id, let assignee = try await tx.get(User.self, id: assigneeId) {
                recipients.append(assignee.email)
            }
            guard status == "down", let incident, let phone = user.phone else { return (recipients, [], nil) }
            let text = Texts.fit(name: monitor.name, detail: failure) { name, detail in
                "Vigie: \(name) is down" + (detail.map { " (\($0))" } ?? "") + ". Reply 1 to take it."
            }
            return (recipients, [(user: user.id, phone: phone)], "\(text) \(try Roost.url("/incidents/\(incident)"))")
        case let .everyone(unreachable):
            if let unreachable, status == "down", let incident {
                try await IncidentLog.write(
                    .note, body: "\(unreachable.displayName) is on call but can't be paged: alerted every responder.", incident: incident, in: tx
                )
            }
            return (try await OrganizationsContext(repo: tx).responderEmails(of: monitor.organizationId), [], nil)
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
    /// again. Each step writes its entry, signed by Vigie. Returns the incident it changed,
    /// or the one still open when the monitor was down before a maintenance window and
    /// still is after it.
    private static func trackIncident(of monitor: Monitor, status: String, failure: String? = nil, repo: any Repo) async throws -> UUID? {
        let now = Date.now
        let monitorId = monitor.id
        if status == "down", monitor.lastStatus != "down" {
            let latest = try await repo.query(Incident.self)
                .where { $0.monitorId == monitorId && $0.closedAt.isNull() }
                .orderBy(\.startedAt, .desc)
                .first()
            if let latest, !latest.isRecovered {
                return latest.id
            }
            let relapse = latest.flatMap { incident in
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
            // A heartbeat's reason is its silence, which the default sentence says.
            let reason = monitor.isHeartbeat ? nil : failure.map { "\(monitor.name) stopped answering: \($0)." }
            try await IncidentLog.write(.opened, body: reason, incident: opened.id, in: repo)
            return opened.id
        } else if status == "up", monitor.lastStatus != "up" {
            // Down, in maintenance, or not checked yet.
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
