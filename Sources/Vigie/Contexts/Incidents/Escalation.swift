import Roost

/// An incident nobody takes. Once its organization's delay has passed since it opened,
/// if its monitor is still down and no responder has it, Vigie alerts the admins, once.
/// With an on-call rotation, it alerts every responder and admin instead, by mail, and by
/// text where they confirmed a number.
///
/// A delayed job waits out the delay: `UptimeContext` pushes one when an incident opens or
/// its monitor goes down again, and `rearm` pushes one for each waiting incident when an
/// admin changes the delay. The job checks everything again when it runs, so a job that
/// comes too early or too late does nothing. One due during a maintenance window pushes
/// itself again for the window's end. Each minute, `sweep` catches an incident whose job
/// never ran, such as one lost with the queue or one loaded by the demo seed.
enum Escalation {
    enum Outcome: Equatable, Sendable {
        case escalated
        /// Its delay hasn't passed yet.
        case notYet
        /// Taken, recovered, closed, escalated already, or the organization doesn't escalate.
        case notNeeded
        /// Due, but its monitor is in a maintenance window: it waits for the window's end.
        case paused(until: Date)
    }

    /// How long until `incident` escalates, or nil if it never will: its organization
    /// doesn't escalate, or a responder has it.
    static func delay(of incident: Incident, in organization: Organization, now: Date = .now) -> Duration? {
        guard let minutes = organization.escalationMinutes, incident.assigneeId == nil else { return nil }
        let due = incident.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
        return .seconds(max(0, due.timeIntervalSince(now)))
    }

    /// Pushes the job that escalates `incident` once `delay` has passed.
    static func schedule(_ incident: UUID, after delay: Duration, on jobs: any RoostJobQueue) async throws {
        try await jobs.push(EscalateIncidentJob.self, parameters: .init(incidentId: incident), options: JobOptions(delay: delay))
    }

    /// After an admin changes the delay: a job for each incident of the organization that
    /// is still waiting for a responder, on the new delay. The jobs already queued do
    /// nothing if they come too early.
    static func rearm(_ organization: Organization, jobs: any RoostJobQueue, repo: any Repo, now: Date = .now) async throws {
        guard organization.escalationMinutes != nil else { return }
        let organizationId = organization.id
        let monitors = try await repo.query(Monitor.self).where { $0.organizationId == organizationId }.select(\.id).all()
        guard !monitors.isEmpty else { return }
        let waiting = try await repo.query(Incident.self)
            .where { $0.monitorId.in(monitors) && $0.closedAt.isNull() && $0.endedAt.isNull() && $0.assigneeId.isNull() }
            .all()
        for incident in waiting {
            guard let delay = delay(of: incident, in: organization, now: now) else { continue }
            try await schedule(incident.id, after: delay, on: jobs)
        }
    }

    /// The incidents that may be due and that Vigie hasn't escalated: open, still down,
    /// nobody on them, and older than the shortest delay. `escalate` checks the rest.
    static func overdue(now: Date = .now, repo: any Repo) async throws -> [UUID] {
        let shortest = TimeInterval((Organization.escalationChoices.min() ?? 5) * 60)
        let opened = now.addingTimeInterval(-shortest)
        let waiting = try await repo.query(Incident.self)
            .where { $0.closedAt.isNull() && $0.endedAt.isNull() && $0.assigneeId.isNull() && $0.startedAt <= opened }
            .all()
        guard !waiting.isEmpty else { return [] }
        let escalatedKind = IncidentEntry.Kind.escalated
        let escalated = try await Set(repo.query(IncidentEntry.self)
            .where { $0.incidentId.in(waiting.map(\.id)) && $0.kind == escalatedKind }
            .all()
            .map(\.incidentId))
        return waiting.map(\.id).filter { !escalated.contains($0) }
    }

    /// The safety net under the delayed jobs, run each minute: escalates each overdue
    /// incident that is due. Returns those it escalated.
    @discardableResult
    static func sweep(
        now: Date = .now, repo: any Repo, mailer: any MailDelivery, jobs: (any RoostJobQueue)?
    ) async throws -> [UUID] {
        var escalated: [UUID] = []
        for id in try await overdue(now: now, repo: repo) {
            if try await escalate(id, now: now, repo: repo, mailer: mailer, jobs: jobs) == .escalated {
                escalated.append(id)
            }
        }
        return escalated
    }

    /// Alerts the admins about `id` if it's due: its delay has passed, its monitor is
    /// still down, nobody has it, and Vigie hasn't escalated it before. The feed says so in
    /// the transaction that queues the alerts, which go out once it commits.
    @discardableResult
    static func escalate(
        _ id: UUID, now: Date = .now, repo: any Repo, mailer: any MailDelivery, jobs: (any RoostJobQueue)?
    ) async throws -> Outcome {
        let webhooks = jobs != nil
        let (outcome, monitor): (Outcome, UUID?) = try await repo.transaction { tx in
            // Locked, so a responder who takes it now waits for this to end, and sees it.
            guard let incident = try await tx.query(Incident.self).where({ $0.id == id }).lock(.update).first(),
                  !incident.isClosed, !incident.isRecovered, incident.assigneeId == nil,
                  let monitor = try await tx.get(Monitor.self, id: incident.monitorId),
                  let organization = try await tx.get(Organization.self, id: monitor.organizationId),
                  let minutes = organization.escalationMinutes
            else { return (.notNeeded, nil) }
            let earlier = try await tx.query(IncidentEntry.self)
                .where { $0.incidentId == id && $0.kind == IncidentEntry.Kind.escalated }
                .first()
            guard earlier == nil else { return (.notNeeded, nil) }
            guard now >= incident.startedAt.addingTimeInterval(TimeInterval(minutes * 60)) else { return (.notYet, nil) }
            // A failure just after the window isn't news yet either (MaintenanceContext.settle).
            if let window = try await MaintenanceContext.active(for: monitor.id, at: now, in: tx) {
                return (.paused(until: window.endsAt.addingTimeInterval(MaintenanceContext.settle)), nil)
            }
            if let window = try await MaintenanceContext.settling(for: monitor.id, at: now, in: tx) {
                return (.paused(until: window.endsAt.addingTimeInterval(MaintenanceContext.settle)), nil)
            }

            let organizations = OrganizationsContext(repo: tx)
            let admins = try await organizations.adminEmails(of: organization.id)
            let responders = try await organizations.responderEmails(of: organization.id)
            let link = try Roost.url("/incidents/\(id)")
            let onCall = OnCallContext(organizationId: organization.id, repo: tx)
            let rotation = try await onCall.schedule() != nil
            let alerted = if rotation {
                "Vigie alerts every responder and admin: by mail, and by text where they confirmed a number."
            } else if responders.isEmpty {
                "\(organization.name) has no responder: nobody got the alert. Make a member a responder, or invite one."
            } else {
                "Responders alerted: \(responders.joined(separator: ", "))."
            }
            let texts = rotation ? try await onCall.reachable() : []
            let textBody = rotation ? Texts.fit(name: monitor.name, detail: nil) { name, _ in
                "Vigie: nobody has taken the \(name) incident in \(minutes) min. Reply 1 to take it."
            } + " \(link)" : nil

            try await IncidentLog.write(
                .escalated,
                body: "Nobody took the incident within \(minutes) min. Vigie alerts \(rotation ? "every responder and admin" : "the admins").",
                incident: id, in: tx
            )
            try await MonitorAlert.enqueue(
                for: monitor, incident: id, recipients: rotation ? Array(Set(admins + responders)).sorted() : admins,
                webhooks: webhooks, in: tx,
                subject: "Nobody has taken the \(monitor.name) incident",
                body: """
                \(monitor.name) (\(monitor.target)) has been down since \(UTC.minute(incident.startedAt)) UTC, \
                and nobody has taken its incident in \(minutes) min.

                \(alerted)

                Take it, or hand it to a responder, from the war room: \(link)
                """,
                webhookText: "Nobody has taken the \(monitor.name) incident in \(minutes) min: \(link)",
                texts: texts, textBody: textBody
            )
            return (.escalated, monitor.id)
        }
        if case let .paused(until) = outcome, let jobs {
            try await schedule(id, after: .seconds(max(0, until.timeIntervalSince(now))), on: jobs)
        }
        guard let monitor else { return outcome }
        await IncidentEvent.broadcast(id)
        // Its ticket on the rail, and its row in the list, now say the admins know.
        if let watched = try? await repo.get(Monitor.self, id: monitor) {
            await MonitorEvent.broadcast(for: watched)
        }
        try await MonitorAlert.deliverPending(for: monitor, repo: repo, mailer: mailer, jobs: jobs)
        return outcome
    }
}
