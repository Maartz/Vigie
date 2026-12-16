import Roost

@Schema("organizations")
struct Organization {
    /// The delays an admin picks from, in minutes.
    static let escalationChoices = [5, 10, 15, 30, 60]

    @ID var id: UUID
    @Column var name: String
    @Timestamp var createdAt: Date
    /// How long after an incident opens Vigie alerts the admins, if nobody has taken it and
    /// its monitor is still down. nil: never.
    @Column var escalationMinutes: Int? = 15
    /// A Slack or Discord webhook that hears of on-call handoffs and covers.
    @Column var onCallWebhookUrl: String?
    /// Whom the channel last heard was on call.
    @Column var onCallAnnouncedUserId: UUID?
    /// The Twilio account that sends the organization's texts: its SID, the number texts
    /// come from, and the auth token, sealed (see `Sealed`).
    @Column var twilioAccountSid: String?
    @Column var twilioFrom: String?
    @Column var twilioAuthTokenSealed: String?
}
