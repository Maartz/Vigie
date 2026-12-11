import Roost

@Schema("incidents")
struct Incident {
    @ID var id: UUID
    @ForeignKey var monitorId: UUID
    @Column var startedAt: Date
    @Column var endedAt: Date?
    @Timestamp var createdAt: Date
    @Timestamp var updatedAt: Date
}
