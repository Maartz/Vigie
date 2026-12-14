import Roost

/// A key to an organization's REST API, sent as `Authorization: Bearer vig_…`. It acts for
/// the admin who created it, and works while they stay admin and nobody revokes it.
@Schema("api_tokens")
struct ApiToken {
    enum Access: String, DatabaseValue, CaseIterable, Codable {
        /// Reads monitors and incidents.
        case read
        /// Also schedules and ends maintenance windows.
        case write

        var name: String {
            switch self {
            case .read: "Read"
            case .write: "Read and write"
            }
        }
    }

    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    @Column var name: String
    @Column var access: Access = .read
    @Column var tokenHash: String
    @Column var prefix: String
    @Column var createdBy: UUID
    @Timestamp var createdAt: Date
    @Column var lastUsedAt: Date?
    @Column var revokedAt: Date?

    var isRevoked: Bool {
        revokedAt != nil
    }
}
