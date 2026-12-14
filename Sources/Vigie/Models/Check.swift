import Roost

@Schema("checks")
struct Check {
    @ID var id: UUID
    @ForeignKey var monitorId: UUID
    @Column var status: String
    @Column var latencyMs: Int?
    /// Why it failed, such as "Timeout after 10 s"; nil when it answered.
    @Column var failure: String?
    @Timestamp var createdAt: Date
    @Timestamp var updatedAt: Date
}
