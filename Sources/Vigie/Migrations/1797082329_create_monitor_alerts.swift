import Roost

struct CreateMonitorAlerts: Migration {
    static let id = "1797082329_create_monitor_alerts"

    var change: MigrationPlan {
        CreateTable("monitor_alerts") { table in
            table.column("id", .named("bigserial")).primaryKey()
            table.column("monitor_id", .uuid).notNull().references("monitors", onDelete: .cascade)
            table.column("destination", .text).notNull()
            table.column("subject", .text)
            table.column("body", .text).notNull()
        }
        CreateIndex("monitor_alerts_monitor_id_index", on: "monitor_alerts", columns: ["monitor_id", "id"])
    }
}
