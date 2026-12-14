import Roost

/// What a member does in an incident's room. Every member of the incident's organization
/// reads it. Only responders take the incident, write notes and close it, and nobody once
/// it's closed. Each step writes its entry, signed with the author's role, in the
/// transaction of the change.
struct IncidentsContext: Sendable {
    static let noteLimit = 2000

    let member: Member
    let repo: any Repo

    init(member: Member, repo: any Repo) {
        self.member = member
        self.repo = repo
    }

    /// The reader of `id`'s room, as a member of the incident's organization, which may not
    /// be the one they work in: a link from an alert works from any organization. 404 for
    /// anyone else, as for an incident that doesn't exist.
    init(_ conn: Connection, incident id: UUID) async throws {
        let repo = conn.repo()
        guard let incident = try await repo.get(Incident.self, id: id),
              let monitor = try await repo.get(Monitor.self, id: incident.monitorId),
              let member = try await Member.of(conn, in: monitor.organizationId)
        else {
            throw NexusHTTPError(.notFound, message: "No incident here")
        }
        self.init(member: member, repo: repo)
    }

    /// The room of the incident: the incident, its monitor, its feed, and who has it.
    func room(_ id: UUID) async throws -> IncidentRoom {
        guard let incident = try await repo.get(Incident.self, id: id),
              let monitor = try await repo.get(Monitor.self, id: incident.monitorId),
              monitor.organizationId == member.organizationId
        else {
            throw NexusHTTPError(.notFound, message: "No incident here")
        }
        let assignee = try await email(of: incident.assigneeId)
        let closer = incident.isClosed ? try await email(of: incident.closedBy) ?? "Vigie" : nil
        let organization = try await repo.get(Organization.self, id: monitor.organizationId)
        return try await IncidentRoom(
            incident: incident, monitor: monitor, entries: IncidentLog.entries(of: id, in: repo),
            assignee: assignee, closer: closer, escalationMinutes: organization?.escalationMinutes
        )
    }

    /// The responder takes the incident, from whoever had it.
    func take(_ id: UUID) async throws {
        let member = member
        try await write(id) { incident, tx in
            guard incident.assigneeId != member.user.id else { throw Self.refusal("It's already yours") }
            var previous: String?
            if let assignee = incident.assigneeId {
                previous = try await tx.get(User.self, id: assignee)?.email
            }
            _ = try await tx.update(Incident.self, id: incident.id, Changes<Incident>().setting(\.assigneeId, to: member.user.id))
            try await IncidentLog.write(.taken, body: previous, incident: incident.id, by: member, in: tx)
        }
    }

    func note(_ id: UUID, _ body: String) async throws {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw Self.problem("body", "Write something first") }
        guard body.count <= Self.noteLimit else { throw Self.problem("body", "Keep the note under 2,000 characters") }
        let member = member
        try await write(id) { incident, tx in
            try await IncidentLog.write(.note, body: body, incident: incident.id, by: member, in: tx)
        }
    }

    /// Closes the incident with its cause. Before the monitor recovers, the feed says it
    /// closed without recovery, as for a site shut down for good.
    func close(_ id: UUID, cause: String) async throws {
        let cause = cause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cause.isEmpty else { throw Self.problem("cause", "Give the cause") }
        guard cause.count <= Self.noteLimit else { throw Self.problem("cause", "Keep the cause under 2,000 characters") }
        let member = member
        try await write(id) { incident, tx in
            _ = try await tx.update(Incident.self, id: incident.id, Changes<Incident>()
                .setting(\.closedAt, to: Date.now)
                .setting(\.closedBy, to: member.user.id)
                .setting(\.cause, to: cause))
            try await IncidentLog.write(
                incident.isRecovered ? .closed : .closedUnrecovered, body: cause, incident: incident.id, by: member, in: tx
            )
        }
    }

    /// Changes an open incident of the member's organization. The incident's row stays
    /// locked until the transaction ends, so two responders who take it at once each see
    /// the other's take.
    private func write(_ id: UUID, _ change: @escaping @Sendable (Incident, any Repo) async throws -> Void) async throws {
        guard member.can(.actOnIncident) else {
            throw NexusHTTPError(.forbidden, message: "Only responders act on an incident")
        }
        let organizationId = member.organizationId
        let monitor = try await repo.atomically { tx in
            guard let incident = try await tx.query(Incident.self).where({ $0.id == id }).lock(.update).first(),
                  let monitor = try await tx.get(Monitor.self, id: incident.monitorId),
                  monitor.organizationId == organizationId
            else {
                throw NexusHTTPError(.notFound, message: "No incident here")
            }
            guard !incident.isClosed else { throw Self.refusal("This incident is closed") }
            try await change(incident, tx)
            return monitor
        }
        await IncidentEvent.broadcast(id)
        // The monitor's pages list its incidents and their state.
        await MonitorEvent.broadcast(for: monitor)
    }

    private func email(of user: UUID?) async throws -> String? {
        guard let user else { return nil }
        return try await repo.get(User.self, id: user)?.email
    }

    private static func problem(_ field: String, _ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(field: field, message)
        return errors
    }

    private static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
    }
}

/// An incident's room, as its page shows it.
struct IncidentRoom: Sendable {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    /// Who has the incident.
    let assignee: String?
    /// Who closed it: a responder, or Vigie for the incidents before the war room.
    let closer: String?
    /// The organization's escalation delay; nil when it doesn't escalate.
    var escalationMinutes: Int? = nil

    /// When Vigie alerts the admins if nobody takes the incident first, or nil: a responder
    /// has it, it recovered or closed, it escalated already, or nothing escalates.
    var escalatesAt: Date? {
        guard let minutes = escalationMinutes, incident.assigneeId == nil, !incident.isRecovered, !incident.isClosed,
              !entries.contains(where: { $0.kind == .escalated })
        else { return nil }
        return incident.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
    }
}
