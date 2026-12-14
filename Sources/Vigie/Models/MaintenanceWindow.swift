import Roost

/// A planned stop of a monitor's site. While it lasts, Vigie still checks the monitor, but a
/// failed check opens no incident and sends no alert, and it doesn't count against uptime.
@Schema("maintenance_windows")
struct MaintenanceWindow {
    @ID var id: UUID
    @ForeignKey var monitorId: UUID
    @Column var startsAt: Date
    @Column var endsAt: Date
    @Column var reason: String
    @Column var createdBy: UUID
    @Timestamp var createdAt: Date

    func isActive(at now: Date = .now) -> Bool {
        startsAt <= now && now < endsAt
    }

    func isUpcoming(at now: Date = .now) -> Bool {
        now < startsAt
    }

    func isOver(at now: Date = .now) -> Bool {
        endsAt <= now
    }
}

extension Check {
    /// The status of a check that failed during a maintenance window.
    static let maintenance = "maintenance"
}
