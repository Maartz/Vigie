import Roost

/// The organization's audit trail. Write to it in the transaction of the change it
/// records: no change without a trace, and no trace without a change.
enum AuditLog {
    /// `via` names what acted for `actor`, such as an API token: the log then reads
    /// "ada@acme.test via API token “Deploy”".
    static func record(
        _ action: String, by actor: User?, via: String? = nil, organization: UUID, subject: (type: String, id: String),
        details: [String: String] = [:], reason: String? = nil, in tx: any Repo
    ) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var event = AuditEvent()
        event.organizationId = organization
        event.actorId = actor?.id
        event.actorEmail = [actor?.email ?? "Vigie", via.map { "via \($0)" }].compactMap { $0 }.joined(separator: " ")
        event.action = action
        event.subjectType = subject.type
        event.subjectId = subject.id
        event.details = try String(decoding: encoder.encode(details), as: UTF8.self)
        event.reason = reason
        _ = try await tx.insert(event)
    }

    /// How many events a page of the log shows.
    static let pageSize = 50

    /// A page of the organization's trail, newest first.
    static func page(_ number: Int, of organization: UUID, size: Int = pageSize, in repo: any Repo) async throws -> (events: [AuditEvent], pagination: Pagination) {
        let (events, pagination) = try await repo.query(AuditEvent.self)
            .where { $0.organizationId == organization }
            .orderBy(\.id, .desc)
            .paginate(number, size: size)
        return (events, pagination)
    }

    static func events(of organization: UUID, limit: Int = 200, in repo: any Repo) async throws -> [AuditEvent] {
        try await repo.query(AuditEvent.self)
            .where { $0.organizationId == organization }
            .orderBy(\.id, .desc)
            .limit(limit)
            .all()
    }
}

extension Monitor {
    var auditFields: [String: String] {
        [
            "name": name, "kind": kind, "url": url,
            "periodMinutes": periodMinutes.map(String.init) ?? "none",
            "webhookUrl": webhookUrl == nil ? "none" : "set",
        ]
    }

    func auditChanges(to after: Monitor) -> [String: String] {
        var changes: [String: String] = [:]
        for (field, value) in after.auditFields where auditFields[field] != value {
            changes[field] = "\(auditFields[field] ?? "none") → \(value)"
        }
        if webhookUrl != after.webhookUrl {
            changes["webhookUrl"] = "changed"
        }
        return changes
    }
}
