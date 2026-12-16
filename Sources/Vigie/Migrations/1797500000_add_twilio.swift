import Roost

struct AddTwilio: Migration {
    static let id = "1797500000_add_twilio"

    var change: MigrationPlan {
        // The organization's own Twilio account, which sends its texts. The token is sealed
        // with a key derived from ROOST_SECRET_KEY_BASE.
        AlterTable("organizations") { table in
            table.add("twilio_account_sid", .text)
            table.add("twilio_from", .text)
            table.add("twilio_auth_token_sealed", .text)
        }
    }
}
