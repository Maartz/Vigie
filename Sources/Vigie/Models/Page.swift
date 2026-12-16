import Roost

/// A text that paged someone about an incident, on the number it went to. A reply from
/// that number takes the last incident it was paged about.
@Schema("pages")
struct Page {
    @ID var id: UUID
    @ForeignKey var incidentId: UUID
    @ForeignKey var userId: UUID
    @Column var phone: String
    @Timestamp var createdAt: Date
}
