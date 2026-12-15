import Roost

/// Who has an incident's room open. A member of the incident's organization joins
/// `incident:<id>`, and Presence tracks them under their user id: once, however many tabs
/// they open. The room's actions go through its live page; this channel takes no event.
struct IncidentChannel: Channel {
    func join(topic: String, payload _: ChannelPayload, socket: ChannelSocket) async throws -> ChannelPayload {
        guard let userId = socket.assigns["userID"] as? UUID,
              let repo = socket.assigns["repo"] as? any Repo,
              let incidentId = UUID(uuidString: String(topic.dropFirst("incident:".count))),
              let member = try await Self.member(userId, of: incidentId, in: repo)
        else {
            throw ChannelError.unauthorized("Not a member of this incident's organization")
        }
        try await Presence.track(socket, topic: topic, key: userId.uuidString, meta: [
            "email": member.user.email,
            "name": member.user.displayName,
            "initials": member.user.person.initials,
            "role": member.role.rawValue,
            "external": member.membership.external,
        ])
        return [:]
    }

    func handle(event _: String, payload _: ChannelPayload, socket _: ChannelSocket) async throws {
        throw ChannelError.unauthorized("This channel takes no events")
    }

    func leave(topic _: String, payload _: ChannelPayload, socket _: ChannelSocket) async {}

    /// The user's active membership in the organization of the incident.
    static func member(_ userId: UUID, of incidentId: UUID, in repo: any Repo) async throws -> Member? {
        guard let user = try await repo.get(User.self, id: userId),
              let incident = try await repo.get(Incident.self, id: incidentId),
              let monitor = try await repo.get(Monitor.self, id: incident.monitorId)
        else { return nil }
        return try await Member.of(user, in: monitor.organizationId, repo: repo)
    }
}
