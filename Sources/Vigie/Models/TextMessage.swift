import Roost

@Schema("text_messages")
struct TextMessage {
    enum Direction: String, DatabaseValue, CaseIterable, Codable {
        case outgoing = "out"
        case incoming = "in"
    }

    @ID var id: UUID
    @Column var direction: Direction = .outgoing
    @Column var phone: String
    @Column var body: String
    @Timestamp var createdAt: Date
}
