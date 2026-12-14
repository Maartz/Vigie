import Roost

struct ArchiveMonitors: Migration {
    static let id = "1797196949_archive_monitors"

    var change: MigrationPlan {
        AlterTable("monitors") { table in
            table.add("archived_at", .timestamptz)
        }

        // A monitor is archived, never deleted: the database refuses to delete one that
        // has incidents, instead of deleting them with it.
        Reversible {
            AlterTable("incidents") { table in
                table.dropConstraint("incidents_monitor_id_fkey")
                table.foreignKey("monitor_id", references: "monitors", onDelete: .restrict)
            }
        } down: {
            AlterTable("incidents") { table in
                table.dropConstraint("incidents_monitor_id_fkey")
                table.foreignKey("monitor_id", references: "monitors", onDelete: .cascade)
            }
        }
    }
}
