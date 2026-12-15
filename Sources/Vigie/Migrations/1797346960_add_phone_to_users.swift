import Roost

struct AddPhoneToUsers: Migration {
    static let id = "1797346960_add_phone_to_users"

    var change: MigrationPlan {
        AlterTable("users") { table in
            table.add("phone", .text)
            table.add("phone_confirmed_at", .timestamptz)
            table.unique("users_phone_key", columns: ["phone"])
        }
    }
}
