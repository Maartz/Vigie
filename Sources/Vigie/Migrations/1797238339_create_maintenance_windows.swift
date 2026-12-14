import Roost

struct CreateMaintenanceWindows: Migration {
    static let id = "1797238339_create_maintenance_windows"

    var change: MigrationPlan {
        CreateTable("maintenance_windows") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("monitor_id", .uuid).notNull().references("monitors")
            table.column("starts_at", .timestamptz).notNull()
            table.column("ends_at", .timestamptz).notNull()
            table.column("reason", .text).notNull()
            table.column("created_by", .uuid).notNull().references("users")
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            // Equal when a window is ended the instant it starts.
            table.check("maintenance_windows_order_check", sql: "starts_at <= ends_at")
        }
        // Each check asks whether its monitor is in a window now.
        CreateIndex("maintenance_windows_monitor_index", on: "maintenance_windows", columns: ["monitor_id", "ends_at"])
    }
}
