import Roost

@Schema("monitors")
struct Monitor {
    @ID var id: UUID
    @ForeignKey var userId: UUID
    @Column var name: String
    @Column var url: String
    @Timestamp var createdAt: Date
    @Timestamp var updatedAt: Date

    @Column var lastStatus: String? // up, down or nil
    @Column var lastLatencyMs: Int?
    @Column var lastCheckedAt: Date?

    @Column var webhookUrl: String?
}
