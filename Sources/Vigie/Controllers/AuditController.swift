import Roost

/// The audit trail as CSV, for admins and observers, narrowed as the log was. The export
/// itself goes in the trail: who took a copy, of which days, and of what.
struct AuditController: Controller {
    enum Action: String, ControllerAction {
        case export, moved
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .export: export
        case .moved: moved
        }
    }

    /// The log moved under the organization; old links follow it.
    static func moved(_ conn: Connection) async throws -> Connection {
        conn.redirect(to: "/organization/audit")
    }

    static func export(_ conn: Connection) async throws -> Connection {
        let member = try await Member.current(conn)
        guard member.can(.viewAudit) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't show the audit log")
        }
        let repo = conn.repo()
        guard let organization = try await repo.get(Organization.self, id: member.organizationId) else {
            throw NexusHTTPError(.notFound, message: "No organization here")
        }
        let export: AuditExport
        do {
            export = try AuditExport(
                organization: organization, from: conn.queryParams["from"], to: conn.queryParams["to"],
                filter: AuditFilter { conn.queryParams[$0] }
            )
        } catch {
            return conn.putFlash(.error, messages(error).joined(separator: ". ")).redirect(to: "/organization/audit")
        }
        var details = ["from": UTC.day(export.from), "to": UTC.day(export.through)]
        details["search"] = export.filter.search.isEmpty ? nil : export.filter.search
        details["what"] = export.filter.what?.rawValue
        if let who = export.filter.who {
            details["who"] = try await who == AuditFilter.vigie ? "Vigie" : Self.email(of: who, in: organization.id, repo: repo)
        }
        try await repo.atomically { [details] tx in
            try await AuditLog.record(
                "audit.exported", by: member.user, organization: organization.id,
                subject: (type: "organization", id: organization.id.uuidString),
                details: details, in: tx
            )
        }
        await OrganizationEvent.broadcast(organization.id)
        // Streamed: RoostTest can't read this body (FRICTIONS #63).
        return conn.putRespContentType("text/csv; charset=utf-8")
            .putRespHeader("Content-Disposition", "attachment; filename=\"\(export.filename)\"")
            .sendChunked { writer in
                try await export.write(to: &writer, repo: repo)
            }
    }

    /// The member's email, as the trail writes people; their id if they're no member here.
    private static func email(of id: String, in organization: UUID, repo: any Repo) async throws -> String {
        guard let userId = UUID(uuidString: id),
              try await repo.query(Membership.self).where({ $0.organizationId == organization && $0.userId == userId }).first() != nil,
              let user = try await repo.get(User.self, id: userId)
        else { return id }
        return user.email
    }

    private static func messages(_ errors: ValidationErrors) -> [String] {
        errors.fieldErrors.sorted { $0.key > $1.key }.flatMap(\.value) + errors.modelErrors
    }
}
