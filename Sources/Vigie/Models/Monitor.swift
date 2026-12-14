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
    @Column var lastCheckedAt: Date?

    @Column var webhookUrl: String?

    @Column var kind: String // http or heartbeat
    @Column var periodMinutes: Int?
    @Column var pingToken: String?

    /// When it left the list. Vigie no longer checks it; its history stays.
    @Column var archivedAt: Date?
}

extension Monitor {
    var isArchived: Bool {
        archivedAt != nil
    }

    var isHeartbeat: Bool {
        kind == "heartbeat"
    }

    var deadline: Date? {
        guard isHeartbeat, let periodMinutes else { return nil }
        let period = Double(periodMinutes) * 60
        return (lastCheckedAt ?? createdAt).addingTimeInterval(period + max(period / 10, 60))
    }

    func missedPing(at now: Date) -> Bool {
        guard lastStatus != "down", let deadline else { return false }
        return now > deadline
    }

    static func newPingToken() -> String {
        (0 ..< 16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    var target: String {
        isHeartbeat ? "a ping every \(periodMinutes ?? 0) min" : url
    }
}
