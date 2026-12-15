import Roost

@Schema("monitors")
struct Monitor {
    @ID var id: UUID
    @ForeignKey var organizationId: UUID
    @Column var name: String
    @Column var url: String
    @Timestamp var createdAt: Date
    @Timestamp var updatedAt: Date

    @Column var lastStatus: String? // up, down or nil
    @Column var lastLatencyMs: Int?
    /// Why the last check failed; nil when it answered.
    @Column var lastFailure: String?
    @Column var lastCheckedAt: Date?

    @Column var webhookUrl: String?

    @Column var kind: String // http or heartbeat
    @Column var periodMinutes: Int?
    @Column var pingToken: String?

    /// When it left the list. Vigie no longer checks it; its history stays.
    @Column var archivedAt: Date?

    /// false keeps it off the public status page; nil shows it, as true does. Optional so
    /// that a form may leave it out (FRICTIONS #49).
    @Column var onStatusPage: Bool?
    /// What customers read on the status page; nil for the monitor's own name.
    @Column var publicName: String?
}

extension Monitor {
    var isArchived: Bool {
        archivedAt != nil
    }

    var isHeartbeat: Bool {
        kind == "heartbeat"
    }

    var isPublic: Bool {
        onStatusPage != false
    }

    /// Its name on the status page and in the updates' emails.
    var publicTitle: String {
        publicName ?? name
    }

    var deadline: Date? {
        deadline(after: nil)
    }

    /// A period and its grace after the last ping, or after `start` when it's later, such
    /// as the end of a maintenance window.
    func deadline(after start: Date?) -> Date? {
        guard isHeartbeat, let periodMinutes else { return nil }
        let period = Double(periodMinutes) * 60
        let since = Swift.max(lastCheckedAt ?? createdAt, start ?? .distantPast)
        return since.addingTimeInterval(period + Swift.max(period / 10, 60))
    }

    func missedPing(at now: Date, after start: Date? = nil) -> Bool {
        guard lastStatus != "down", let deadline = deadline(after: start) else { return false }
        return now > deadline
    }

    static func newPingToken() -> String {
        (0 ..< 16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    var target: String {
        isHeartbeat ? "a ping every \(periodMinutes ?? 0) min" : url
    }
}
