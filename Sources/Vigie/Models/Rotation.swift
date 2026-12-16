import Roost

/// An organization's on-call rotation: its rule, and through `RotationMember` who takes turns.
@Schema("rotations")
struct Rotation {
    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    @Column var cadence: OnCallSchedule.Cadence = .weekly
    @Column var weekday: Int?
    @Column var minute: Int
    @Column var timeZone: String
    @Column var startsAt: Date
    @Timestamp var updatedAt: Date
}

/// A member's place in a rotation, counted from 0.
@Schema("rotation_members")
struct RotationMember {
    @ID var id: UUID
    @ForeignKey var rotationId: UUID
    @ForeignKey var userId: UUID
    @Column var position: Int
}
