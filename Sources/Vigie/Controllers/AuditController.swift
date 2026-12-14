import Roost

/// The audit trail as CSV, for admins and observers. The export itself goes in the trail:
/// who took a copy, and of which days.
struct AuditController: Controller {
    enum Action: String, ControllerAction {
        case export
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .export: export
        }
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
            export = try AuditExport(organization: organization, from: conn.queryParams["from"], to: conn.queryParams["to"])
        } catch {
            return conn.putFlash(.error, messages(error).joined(separator: ". ")).redirect(to: "/audit")
        }
        let (from, through) = (UTC.day(export.from), UTC.day(export.through))
        try await repo.atomically { tx in
            try await AuditLog.record(
                "audit.exported", by: member.user, organization: organization.id,
                subject: (type: "organization", id: organization.id.uuidString),
                details: ["from": from, "to": through], in: tx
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

    private static func messages(_ errors: ValidationErrors) -> [String] {
        errors.fieldErrors.sorted { $0.key > $1.key }.flatMap(\.value) + errors.modelErrors
    }
}
