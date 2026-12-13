import Roost

@Schema("organizations")
struct Organization {
    @ID var id: UUID
    @Column var name: String
    @Timestamp var createdAt: Date
}
