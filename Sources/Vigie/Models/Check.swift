import Roost

@Schema("checks")
struct Check {
    @ID var id: UUID
    @ForeignKey var monitorId: UUID
    @Column var status: String
    @Column var latencyMs: Int?
    @Timestamp var createdAt: Date
    @Timestamp var updatedAt: Date
}
