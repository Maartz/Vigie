import Roost

struct CreateIncidents: Migration {
    static let id = "1796985780_create_incidents"

    var change: MigrationPlan {
        CreateTable("incidents") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("monitor_id", .uuid).notNull().references("monitors", onDelete: .cascade)
            table.column("started_at", .timestamptz).notNull()
            table.column("ended_at", .timestamptz)
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.column("updated_at", .timestamptz).notNull().default(.sql("NOW()"))
        }
        CreateIndex("incidents_monitor_id_index", on: "incidents", columns: ["monitor_id"])
    }
}
