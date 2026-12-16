import Roost

/// What the rail at the top of every page shows: the organization's incidents still down,
/// who has each one, and when Vigie alerts the admins about those nobody has.
///
/// The layout renders it from what `fetchNowRail()` loads, so every page has it, live or
/// not. A live page only updates its own content, never the layout (FRICTIONS #78): the
/// browser keeps the rail current through `/rail/stream`, which renders it again each time
/// `changed(_:)` says an incident opened, recovered, was taken, escalated or closed.
struct NowRail: Sendable {
    struct Ticket: Sendable {
        let incident: Incident
        let monitor: Monitor
        /// Who has it; nil while nobody does.
        let assignee: Person?
        /// When Vigie alerts the admins if nobody takes it; nil once it did, while someone
        /// has it, or in an organization that doesn't escalate.
        let escalatesAt: Date?
        let escalated: Bool
        /// When its responder took it.
        var takenAt: Date? = nil
        /// Whom Vigie paged about it, by name, while nobody has it and before it escalates.
        var paged: String? = nil

        var isUnowned: Bool {
            assignee == nil
        }
    }

    /// Nobody's first, the escalation nearest first; then the others, the oldest first.
    var tickets: [Ticket] = []
    var monitors = 0
    var maintenance = 0
    /// The monitors down, including those whose incident a responder closed without recovery.
    var down = 0
    /// Whether the reader can take an incident: an admin or a responder.
    var canTake = false
    /// The reader, so that their own incidents say "You".
    var reader: UUID?

    var unowned: Int {
        tickets.count { $0.isUnowned }
    }

    static func topic(_ organizationId: UUID) -> String {
        "rail:\(organizationId)"
    }

    /// Tells the open rails of the organization to read their incidents again.
    static func changed(_ organizationId: UUID) async {
        try? await vigiePubSub.broadcast(topic(organizationId), event: "changed", payload: [:])
    }

    static func load(for member: Member, repo: any Repo) async throws -> NowRail {
        let organizationId = member.organizationId
        let watched = try await repo.query(Monitor.self)
            .where { $0.organizationId == organizationId && $0.archivedAt.isNull() }
            .all()
        var rail = NowRail(
            monitors: watched.count,
            maintenance: watched.count { $0.lastStatus == Check.maintenance },
            down: watched.count { $0.lastStatus == "down" },
            canTake: member.can(.actOnIncident),
            reader: member.user.id
        )
        guard !watched.isEmpty else { return rail }

        let incidents = try await repo.query(Incident.self)
            .where { $0.monitorId.in(watched.map(\.id)) && $0.endedAt.isNull() && $0.closedAt.isNull() }
            .all()
        guard !incidents.isEmpty else { return rail }

        let assignees = incidents.compactMap(\.assigneeId)
        let people = assignees.isEmpty ? [:] : Dictionary(
            uniqueKeysWithValues: try await repo.query(User.self).where { $0.id.in(assignees) }.all().map { ($0.id, $0.person) }
        )
        let escalatedKind = IncidentEntry.Kind.escalated
        let takenKind = IncidentEntry.Kind.taken
        let handedKind = IncidentEntry.Kind.handedOver
        let textKind = IncidentEntry.Kind.takenByText
        let entries = try await repo.query(IncidentEntry.self)
            .where {
                $0.incidentId.in(incidents.map(\.id))
                    && ($0.kind == escalatedKind || $0.kind == takenKind || $0.kind == handedKind || $0.kind == textKind)
            }
            .orderBy(\.createdAt, .asc)
            .all()
        let escalated = Set(entries.filter { $0.kind == escalatedKind }.map(\.incidentId))
        // The last take or hand-over: someone may take it from another, or give it.
        var takenAt: [UUID: Date] = [:]
        for entry in entries where entry.kind != escalatedKind {
            takenAt[entry.incidentId] = entry.createdAt
        }
        let organization = try await repo.get(Organization.self, id: organizationId)
        let paged = try await OnCallContext.paged(incidents.filter { $0.assigneeId == nil }.map(\.id), in: repo)
        let byId = Dictionary(uniqueKeysWithValues: watched.map { ($0.id, $0) })

        rail.tickets = incidents.compactMap { incident in
            guard let monitor = byId[incident.monitorId] else { return nil }
            let isEscalated = escalated.contains(incident.id)
            // The same rule as `Escalation.delay(of:in:)`, as the time it falls due.
            let due = incident.assigneeId != nil ? nil : organization?.escalationMinutes
                .map { incident.startedAt.addingTimeInterval(TimeInterval($0 * 60)) }
            return Ticket(
                incident: incident, monitor: monitor, assignee: incident.assigneeId.flatMap { people[$0] },
                escalatesAt: isEscalated ? nil : due, escalated: isEscalated,
                takenAt: incident.assigneeId == nil ? nil : takenAt[incident.id],
                paged: isEscalated ? nil : paged[incident.id]
            )
        }
        .sorted { a, b in
            if a.isUnowned != b.isUnowned { return a.isUnowned }
            if a.isUnowned, let x = a.escalatesAt, let y = b.escalatesAt, x != y { return x < y }
            return a.incident.startedAt < b.incident.startedAt
        }
        return rail
    }
}

enum NowRailKey: AssignKey {
    typealias Value = NowRail
}

extension Connection {
    /// The rail `fetchNowRail()` loaded for this page, if it has one.
    var nowRail: NowRail? {
        self[NowRailKey.self]
    }
}
