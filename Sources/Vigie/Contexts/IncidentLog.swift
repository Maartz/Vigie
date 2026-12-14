import Roost

/// An incident's feed. Write to it in the transaction of the change it records, and
/// announce the change once it commits.
enum IncidentLog {
    /// Adds an entry signed by `author`, or by Vigie.
    static func write(
        _ kind: IncidentEntry.Kind, body: String? = nil, incident: UUID, by author: Member? = nil, in tx: any Repo
    ) async throws {
        var entry = IncidentEntry()
        entry.incidentId = incident
        entry.kind = kind
        entry.body = body
        entry.authorId = author?.user.id
        entry.authorEmail = author?.user.email ?? "Vigie"
        entry.authorRole = author?.role
        entry.authorExternal = author?.membership.external ?? false
        _ = try await tx.insert(entry)
    }

    /// The feed, oldest first.
    static func entries(of incident: UUID, in repo: any Repo) async throws -> [IncidentEntry] {
        try await repo.query(IncidentEntry.self)
            .where { $0.incidentId == incident }
            .orderBy(\.id, .asc)
            .all()
    }
}

/// Something changed in an incident's room: its open pages read the feed again.
enum IncidentEvent: Codable, Sendable {
    case changed

    static func topic(_ incident: UUID) -> String {
        "incident-feed:\(incident)"
    }

    static func broadcast(_ incident: UUID) async {
        await vigiePubSub.broadcast(IncidentEvent.changed, to: topic(incident))
    }
}
