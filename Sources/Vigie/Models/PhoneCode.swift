import Roost

@Schema("phone_codes")
struct PhoneCode {
    @ID var id: UUID
    @ForeignKey var userId: UUID
    @Column var phone: String
    @Column var hashedCode: String
    @Column var expiresAt: Date
    @Column var attempts: Int = 0
    @Timestamp var createdAt: Date
}
