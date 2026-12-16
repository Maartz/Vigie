import Roost

/// Someone on call in place of the rotation, from `startsAt` to `endsAt`.
@Schema("on_call_covers")
struct OnCallCover {
    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    /// Who covers.
    @ForeignKey var userId: UUID
    @Column var startsAt: Date
    @Column var endsAt: Date
    /// nil once its author's account is gone.
    @Column var createdBy: UUID?
    @Timestamp var createdAt: Date
}
