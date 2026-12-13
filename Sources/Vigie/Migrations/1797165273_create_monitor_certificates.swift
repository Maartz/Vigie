import Roost

struct CreateMonitorCertificates: Migration {
    static let id = "1797165273_create_monitor_certificates"

    var change: MigrationPlan {
        CreateTable("monitor_certificates") { table in
            table.column("id", .named("bigserial")).primaryKey()
            table.column("monitor_id", .uuid).references("monitors", onDelete: .cascade)
            table.column("expires_at", .timestamptz)
            table.column("checked_at", .timestamptz).notNull()
            table.column("warned_at", .timestamptz)
        }

        CreateIndex("monitor_certificates_monitor_id_index", on: "monitor_certificates", columns: ["monitor_id"]).unique()
    }
}
