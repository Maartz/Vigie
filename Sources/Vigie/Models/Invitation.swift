import Roost

/// An admin's invitation to join their organization, sent by email. The link carries a
/// token the table keeps only hashed. It works once, for a week, for the invited email.
@Schema("invitations")
struct Invitation {
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    /// Trimmed and lowercased, as `User.email`.
    @Column var email: String
    @Column var role: Membership.Role = .responder
    @Column var external: Bool
    @Column var tokenHash: String
    @Column var invitedBy: UUID
    @Timestamp var createdAt: Date
    @Column var expiresAt: Date
    @Column var acceptedAt: Date?
    @Column var revokedAt: Date?

    /// Neither accepted nor revoked, though it may have expired.
    var isOpen: Bool {
        acceptedAt == nil && revokedAt == nil
    }

    /// Its link still works.
    func isPending(at now: Date = .now) -> Bool {
        isOpen && expiresAt > now
    }
}
