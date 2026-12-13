import Roost

@Schema("memberships")
struct Membership {
    enum Role: String, DatabaseValue, CaseIterable, Codable {
        case admin
        case responder
        case observer
    }

    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    @ForeignKey var userId: UUID
    @Column var role: Role = .observer
    @Column var external: Bool
    @Column var invitedBy: UUID?

    @Timestamp var createdAt: Date
    @Column var deactivatedAt: Date?

    var isActive: Bool {
        deactivatedAt == nil
    }
}
