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

    static let pageSize = 25

    /// A page of the events `filter` keeps, newest first unless it asks otherwise.
    static func page(
        _ number: Int, of organization: UUID, matching filter: AuditFilter = AuditFilter(), size: Int = pageSize, in repo: any Repo
    ) async throws -> (events: [AuditEvent], pagination: Pagination) {
        let (events, pagination) = try await filter.apply(repo.query(AuditEvent.self).where { $0.organizationId == organization })
            .paginate(number, size: size)
        return (events, pagination)
    }

    /// What the log calls each action.
    static let actionNames = [
        "organization.created": "Created the organization",
        "organization.renamed": "Renamed the organization",
        "organization.escalation_changed": "Changed when incidents escalate",
        "member.invited": "Invited a member",
        "invitation.accepted": "Joined by invitation",
        "invitation.revoked": "Revoked an invitation",
        "member.role_changed": "Changed a member's role",
        "member.deactivated": "Deactivated a member",
        "member.reactivated": "Reactivated a member",
        "monitor.created": "Created a monitor",
        "monitor.updated": "Changed a monitor",
        "monitor.archived": "Archived a monitor",
        "maintenance.scheduled": "Scheduled maintenance",
        "maintenance.cancelled": "Cancelled maintenance",
        "maintenance.ended": "Ended maintenance early",
        "api_token.created": "Created an API token",
        "api_token.revoked": "Revoked an API token",
        "audit.exported": "Exported the audit log",
        "on_call.rotation_saved": "Saved the on-call rotation",
        "on_call.rotation_removed": "Removed the on-call rotation",
        "on_call.cover_added": "Added an on-call cover",
        "on_call.cover_removed": "Removed an on-call cover",
        "on_call.channel_changed": "Changed the on-call channel",
        "on_call.texts_configured": "Connected Twilio for texts",
        "on_call.texts_removed": "Disconnected Twilio",
    ]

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
