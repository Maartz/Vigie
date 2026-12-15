import Roost

/// The parts of a post-mortem written once the room has closed: what the incident did to
/// customers, and what it leaves to do. Admins and responders write them; every member of
/// the incident's organization reads them. The feed stays as it closed.
struct PostmortemContext: Sendable {
    static let impactLimit = 2000
    static let titleLimit = 200

    let member: Member
    let repo: any Repo

    /// A follow-up as the post-mortem lists it.
    struct Line: Sendable {
        let followUp: FollowUp
        let owner: Person?
        let doneBy: Person?
    }

    /// The incident's follow-ups, the oldest first.
    func followUps(of incident: UUID) async throws -> [Line] {
        let items = try await repo.query(FollowUp.self).where { $0.incidentId == incident }.orderBy(\.createdAt, .asc).all()
        let ids = Set(items.compactMap(\.ownerId) + items.compactMap(\.doneBy))
        let people = ids.isEmpty ? [:] : Dictionary(
            uniqueKeysWithValues: try await repo.query(User.self).where { $0.id.in(Array(ids)) }.all().map { ($0.id, $0.person) }
        )
        return items.map { Line(followUp: $0, owner: $0.ownerId.flatMap { people[$0] }, doneBy: $0.doneBy.flatMap { people[$0] }) }
    }

    /// The organization's active members, who can own a follow-up, by name.
    func owners() async throws -> [Person] {
        let organizationId = member.organizationId
        let memberships = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.deactivatedAt.isNull() }
            .all()
        guard !memberships.isEmpty else { return [] }
        return try await repo.query(User.self).where { $0.id.in(memberships.map(\.userId)) }.all()
            .map(\.person)
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    var canWrite: Bool {
        member.can(.actOnIncident)
    }

    /// Writes what the incident did to customers; an empty text clears it.
    func writeImpact(_ incident: UUID, _ text: String) async throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= Self.impactLimit else { throw Self.problem("impact", "Keep the impact under 2,000 characters") }
        let closed = try await closedIncident(incident)
        _ = try await repo.update(Incident.self, id: closed.id, Changes<Incident>().setting(\.impact, to: text.isEmpty ? nil : text))
    }

    /// Adds a follow-up, owned by an active member of the organization or by nobody yet.
    @discardableResult
    func addFollowUp(to incident: UUID, title: String, owner: UUID?) async throws -> FollowUp {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Self.problem("title", "Say what needs doing") }
        guard title.count <= Self.titleLimit else { throw Self.problem("title", "Keep it under 200 characters") }
        let closed = try await closedIncident(incident)
        if let owner, try await OrganizationsContext(repo: repo).activeMembership(of: owner, in: member.organizationId) == nil {
            throw Self.problem("owner", "Choose a member of the organization")
        }
        var followUp = FollowUp()
        followUp.incidentId = closed.id
        followUp.title = title
        followUp.ownerId = owner
        followUp.createdBy = member.user.id
        return try await repo.insert(followUp)
    }

    /// Ticks the follow-up done, or not done again.
    func toggle(_ id: UUID, of incident: UUID) async throws {
        let closed = try await closedIncident(incident)
        guard let followUp = try await repo.get(FollowUp.self, id: id), followUp.incidentId == closed.id else {
            throw NexusHTTPError(.notFound, message: "No follow-up here")
        }
        let changes = followUp.isDone
            ? Changes<FollowUp>().setting(\.doneAt, to: nil).setting(\.doneBy, to: nil)
            : Changes<FollowUp>().setting(\.doneAt, to: Date.now).setting(\.doneBy, to: member.user.id)
        _ = try await repo.update(FollowUp.self, id: id, changes)
    }

    /// The incident, closed, of the member's organization, for a member who may write.
    private func closedIncident(_ id: UUID) async throws -> Incident {
        guard canWrite else { throw NexusHTTPError(.forbidden, message: "Observers don't write post-mortems") }
        guard let incident = try await repo.get(Incident.self, id: id),
              let monitor = try await repo.get(Monitor.self, id: incident.monitorId),
              monitor.organizationId == member.organizationId
        else { throw NexusHTTPError(.notFound, message: "No incident here") }
        guard incident.isClosed else { throw NexusHTTPError(.conflict, message: "Close the incident first") }
        return incident
    }

    private static func problem(_ field: String, _ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(field: field, message)
        return errors
    }
}
