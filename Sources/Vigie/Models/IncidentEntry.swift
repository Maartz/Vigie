import Roost

/// One line of an incident's feed, signed and timed, frozen as it was. The table is
/// append-only: a trigger refuses UPDATE, DELETE and TRUNCATE.
@Schema("incident_entries")
struct IncidentEntry {
    enum Kind: String, DatabaseValue, CaseIterable, Codable {
        case opened
        case downAgain = "down_again"
        case recovered
        case alertDelivered = "alert_delivered"
        case taken
        case note
        case closed
        case closedUnrecovered = "closed_unrecovered"
        /// Nobody took it in time: Vigie alerted the admins.
        case escalated
        /// A responder told the outside, on the status page: the body is the stage's name
        /// and the message.
        case published
    }

    @ID var id: Int
    @ForeignKey var incidentId: UUID
    @Column var kind: Kind = .note
    /// The note, the cause, the alert's recipient, or who had the incident before.
    @Column var body: String?
    /// nil for Vigie.
    @Column var authorId: UUID?
    @Column var authorEmail: String
    /// The author's role when they wrote it; nil for Vigie.
    @Column var authorRole: Membership.Role?
    @Column var authorExternal: Bool
    @Timestamp var createdAt: Date

    var byVigie: Bool {
        authorId == nil
    }
}
