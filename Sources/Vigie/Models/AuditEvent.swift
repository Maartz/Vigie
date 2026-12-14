import Roost

/// One change in an organization, with who made it, frozen as it was. The table is
/// append-only: a trigger refuses UPDATE, DELETE and TRUNCATE.
@Schema("audit_events")
struct AuditEvent {
    @ID var id: Int
    @ForeignKey var organizationId: UUID
    /// nil for Vigie itself.
    @Column var actorId: UUID?
    @Column var actorEmail: String
    /// Such as `monitor.updated`.
    @Column var action: String
    @Column var subjectType: String
    @Column var subjectId: String
    /// A JSON object of strings.
    @Column var details: String
    @Column var reason: String?
    @Timestamp var createdAt: Date
}
