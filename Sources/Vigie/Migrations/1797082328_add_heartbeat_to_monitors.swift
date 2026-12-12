import Roost

struct AddHeartbeatToMonitors: Migration {
    static let id = "1797082328_add_heartbeat_to_monitors"

    var change: MigrationPlan {
        AlterTable("monitors") { table in
            table.add("kind", .text).notNull().default("http")
            table.add("period_minutes", .integer)
            table.add("ping_token", .text)
            table.unique("monitors_ping_token_key", columns: ["ping_token"])
        }
    }
}
