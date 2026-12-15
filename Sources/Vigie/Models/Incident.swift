import Roost

/// A monitor's outage, from its first failed check. It's open while the monitor is down,
/// recovered once it answers again, and closed when a responder gives its cause.
@Schema("incidents")
struct Incident {
    /// A failure this soon after recovering, before the incident closes, reopens it.
    static let relapseWindow: TimeInterval = 60 * 60

    @ID var id: UUID
    @ForeignKey var monitorId: UUID
    @Column var startedAt: Date
    @Column var endedAt: Date?
    @Timestamp var createdAt: Date
    @Timestamp var updatedAt: Date
    /// The responder who took it.
    @Column var assigneeId: UUID?
    @Column var closedAt: Date?
    /// nil when Vigie closed it, as the migration did for the incidents before the war room.
    @Column var closedBy: UUID?
    @Column var cause: String?
    /// What it did to customers, written for the post-mortem once it closed.
    @Column var impact: String?

    var isRecovered: Bool {
        endedAt != nil
    }

    var isClosed: Bool {
        closedAt != nil
    }
}
