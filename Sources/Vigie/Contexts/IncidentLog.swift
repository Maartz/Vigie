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
        entry.authorName = author?.user.name
        entry.authorRole = author?.role
        entry.authorExternal = author?.membership.external ?? false
        _ = try await tx.insert(entry)
    }

    /// When the incident's monitor was down, from its feed: from each opening or relapse to
    /// the next recovery. Closing without recovery ends the last outage, since the
    /// responder declared the site gone; an outage still going ends at `now`.
    static func outages(in entries: [IncidentEntry], until now: Date = .now) -> [DateInterval] {
        var outages: [DateInterval] = []
        var down: Date?
        for entry in entries {
            switch entry.kind {
            case .opened, .downAgain:
                down = down ?? entry.createdAt
            case .recovered, .closedUnrecovered:
                if let start = down {
                    outages.append(DateInterval(start: start, end: max(start, entry.createdAt)))
                    down = nil
                }
            default:
                break
            }
        }
        if let start = down {
            outages.append(DateInterval(start: start, end: max(start, now)))
        }
        return outages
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
