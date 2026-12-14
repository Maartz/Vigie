import Roost

/// A message to the outside about an incident: its status page shows it, and its
/// subscribers get it by email. A new update follows the last; none is edited.
@Schema("status_updates")
struct StatusUpdate {
    /// Where the incident stands, as status pages usually say it.
    enum Stage: String, DatabaseValue, CaseIterable, Codable {
        case investigating
        case identified
        case monitoring
        case resolved

        var name: String {
            rawValue.capitalized
        }
    }

    static let messageLimit = 1000

    @ID var id: UUID
    @ForeignKey var incidentId: UUID
    @Column var stage: Stage = .investigating
    @Column var message: String
    @Column var authorId: UUID
    @Timestamp var createdAt: Date
}

/// A visitor who gets an organization's status updates by email, once they confirm.
@Schema("status_subscriptions")
struct StatusSubscription {
    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    /// Trimmed and lowercased.
    @Column var email: String
    @Column var token: String
    @Timestamp var createdAt: Date
    @Column var confirmedAt: Date?

    var isConfirmed: Bool {
        confirmedAt != nil
    }
}
