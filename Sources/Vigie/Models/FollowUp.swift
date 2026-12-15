import Roost

/// Something a closed incident leaves to do, such as "Alert on the certificate's expiry".
@Schema("follow_ups")
struct FollowUp {
    @ID var id: UUID
    @ForeignKey var incidentId: UUID
    @Column var title: String
    /// Who does it; nil until someone says.
    @Column var ownerId: UUID?
    @Column var createdBy: UUID
    @Timestamp var createdAt: Date
    @Column var doneAt: Date?
    @Column var doneBy: UUID?

    var isDone: Bool {
        doneAt != nil
    }
}
