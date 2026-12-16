import Roost

/// What a member does in an incident's room. Every member of the incident's organization
/// reads it. Admins and responders take the incident, hand it on, write notes, publish
/// updates and close it; observers follow; nobody acts once it's closed. Each step writes its entry, signed with the author's role, in the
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
        let assignee = try await person(incident.assigneeId)
        let closer = incident.isClosed ? try await person(incident.closedBy)?.displayName ?? "Vigie" : nil
        let organization = try await repo.get(Organization.self, id: monitor.organizationId)
        let lastUpdate = try await repo.query(StatusUpdate.self).where { $0.incidentId == id }.orderBy(\.createdAt, .desc).first()
        return try await IncidentRoom(
            incident: incident, monitor: monitor, entries: IncidentLog.entries(of: id, in: repo),
            assignee: assignee, closer: closer, escalationMinutes: organization?.escalationMinutes,
            lastStage: lastUpdate?.stage,
            subscribers: StatusPage.subscriberCount(of: monitor.organizationId, repo: repo),
            teammates: teammates(), paged: OnCallContext.paged([id], in: repo)[id],
            rotation: OnCallContext(member: member, repo: repo).schedule() != nil
        )
    }

    /// The organization's active members who act on incidents, as the hand-over lists them.
    func teammates() async throws -> [Teammate] {
        let organizationId = member.organizationId
        let memberships = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.deactivatedAt.isNull() }
            .all()
            .filter { $0.role.can(.actOnIncident) }
        guard !memberships.isEmpty else { return [] }
        let users = try await repo.query(User.self).where { $0.id.in(memberships.map(\.userId)) }.orderBy(\.email, .asc).all()
        return users.compactMap { user in
            memberships.first { $0.userId == user.id }.map { Teammate(id: user.id, name: user.displayName, role: $0.role) }
        }
    }

    /// The responder takes the incident, from whoever had it; or, `onlyIfNobodyHasIt`, as
    /// the rail's Take does, only if nobody does, for two responders taking it at once.
    func take(_ id: UUID, onlyIfNobodyHasIt: Bool = false, byText: Bool = false) async throws {
        let member = member
        try await write(id) { incident, tx in
            guard incident.assigneeId != member.user.id else { throw Self.refusal("It's already yours") }
            var previous: String?
            if let assignee = incident.assigneeId {
                previous = try await tx.get(User.self, id: assignee)?.displayName
                if onlyIfNobodyHasIt { throw Self.refusal("\(previous ?? "Someone") took it first") }
            }
            _ = try await tx.update(Incident.self, id: incident.id, Changes<Incident>().setting(\.assigneeId, to: member.user.id))
            try await IncidentLog.write(byText ? .takenByText : .taken, body: previous, incident: incident.id, by: member, in: tx)
        }
    }

    /// Gives the incident to `teammate`, an active admin or responder of its organization,
    /// with what they need to know, which the feed keeps as a note. They get an email, sent
    /// once the change commits, and the feed says when it's delivered.
    func handOver(_ id: UUID, to teammate: UUID, note: String) async throws {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.count <= Self.noteLimit else { throw Self.problem("note", "Keep the note under 2,000 characters") }
        guard teammate != member.user.id else { throw Self.problem("to", "Take the incident instead") }
        let member = member
        try await write(id) { incident, tx in
            guard incident.assigneeId != teammate else { throw Self.problem("to", "It's already theirs") }
            let organizationId = member.organizationId
            guard let user = try await tx.get(User.self, id: teammate),
                  let membership = try await tx.query(Membership.self)
                      .where({ $0.organizationId == organizationId && $0.userId == teammate }).first(),
                  membership.isActive, membership.role.can(.actOnIncident),
                  let monitor = try await tx.get(Monitor.self, id: incident.monitorId)
            else {
                throw Self.problem("to", "Choose an admin or a responder of the organization")
            }
            _ = try await tx.update(Incident.self, id: incident.id, Changes<Incident>().setting(\.assigneeId, to: teammate))
            try await IncidentLog.write(.handedOver, body: user.displayName, incident: incident.id, by: member, in: tx)
            if !note.isEmpty {
                try await IncidentLog.write(.note, body: note, incident: incident.id, by: member, in: tx)
            }
            let mail = try HandoverMail(incident: incident, monitor: monitor, from: member.user, note: note)
            try await MonitorAlert.enqueue(
                for: monitor, incident: incident.id, recipients: [user.email], webhooks: false, in: tx,
                subject: mail.subject, body: mail.body, webhookText: ""
            )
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

    /// Tells the outside where the incident stands: the status page shows the update, and
    /// the organization's confirmed subscribers get it by email once it commits. The feed
    /// records it too. Returns the update, for `StatusPage.notify`.
    @discardableResult
    func publish(_ id: UUID, stage: StatusUpdate.Stage, message: String) async throws -> StatusUpdate {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { throw Self.problem("message", "Write the update first") }
        guard message.count <= StatusUpdate.messageLimit else {
            throw Self.problem("message", "Keep the update under 1,000 characters")
        }
        let member = member
        return try await write(id) { incident, tx in
            guard let monitor = try await tx.get(Monitor.self, id: incident.monitorId), monitor.isPublic else {
                throw Self.refusal("This monitor isn't on the status page: there's nothing to publish")
            }
            var update = StatusUpdate()
            update.incidentId = incident.id
            update.stage = stage
            update.message = message
            update.authorId = member.user.id
            let published = try await tx.insert(update)
            try await IncidentLog.write(.published, body: "\(stage.name). \(message)", incident: incident.id, by: member, in: tx)
            return published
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
    @discardableResult
    private func write<T: Sendable>(_ id: UUID, _ change: @escaping @Sendable (Incident, any Repo) async throws -> T) async throws -> T {
        guard member.can(.actOnIncident) else {
            throw NexusHTTPError(.forbidden, message: "Observers don't act on an incident")
        }
        let organizationId = member.organizationId
        let (monitor, result) = try await repo.atomically { tx in
            guard let incident = try await tx.query(Incident.self).where({ $0.id == id }).lock(.update).first(),
                  let monitor = try await tx.get(Monitor.self, id: incident.monitorId),
                  monitor.organizationId == organizationId
            else {
                throw NexusHTTPError(.notFound, message: "No incident here")
            }
            guard !incident.isClosed else { throw Self.refusal("This incident is closed") }
            return (monitor, try await change(incident, tx))
        }
        await IncidentEvent.broadcast(id)
        // The monitor's pages, the status page among them, list its incidents and their state.
        await MonitorEvent.broadcast(for: monitor)
        return result
    }

    private func person(_ user: UUID?) async throws -> Person? {
        guard let user else { return nil }
        return try await repo.get(User.self, id: user)?.person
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

/// An active member who acts on incidents.
struct Teammate: Sendable, Equatable {
    let id: UUID
    let name: String
    let role: Membership.Role
}

/// An incident's room, as its page shows it.
struct IncidentRoom: Sendable {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    /// Who has the incident.
    let assignee: Person?
    /// Who closed it, by name: a member, or Vigie for the incidents before the war room.
    let closer: String?
    /// The organization's escalation delay; nil when it doesn't escalate.
    var escalationMinutes: Int? = nil
    /// The stage of the last public update; nil before the first.
    var lastStage: StatusUpdate.Stage? = nil
    /// Who gets the public updates by email.
    var subscribers = 0
    /// Who the incident can be handed to.
    var teammates: [Teammate] = []
    /// Whom Vigie paged about it first, by name.
    var paged: String? = nil
    /// Whether the organization has an on-call rotation: escalation then alerts every
    /// responder and admin, instead of the admins.
    var rotation = false

    /// When Vigie escalates if nobody takes the incident first, or nil: a responder
    /// has it, it recovered or closed, it escalated already, or nothing escalates.
    var escalatesAt: Date? {
        guard let minutes = escalationMinutes, incident.assigneeId == nil, !incident.isRecovered, !incident.isClosed,
              !entries.contains(where: { $0.kind == .escalated })
        else { return nil }
        return incident.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
    }
}
