import Roost

struct AddPaging: Migration {
    static let id = "1797412364_add_paging"

    var change: MigrationPlan {
        // How each queued alert goes out, instead of "no subject means a webhook"; and whom a
        // text goes to, for the feed.
        AlterTable("monitor_alerts") { table in
            table.add("channel", .text).notNull().default("email")
            table.add("user_id", .uuid).references("users", onDelete: .cascade)
            table.check("monitor_alerts_channel_check", sql: "channel IN ('email', 'webhook', 'sms')")
        }
        SQL(up: "UPDATE monitor_alerts SET channel = 'webhook' WHERE subject IS NULL;", down: "SELECT 1;")

        // Who got which incident on which number: a reply "1" takes the last one.
        CreateTable("pages") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("incident_id", .uuid).notNull().references("incidents", onDelete: .cascade)
            table.column("user_id", .uuid).notNull().references("users", onDelete: .cascade)
            table.column("phone", .text).notNull()
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
        }
        CreateIndex("pages_phone_created_at_index", on: "pages", columns: ["phone", "created_at"])
        CreateIndex("pages_incident_id_index", on: "pages", columns: ["incident_id"])

        // A reply "1" takes the incident: the feed says so in its own words (task 7).
        // Rolling back fails once a feed holds one: the table is append-only.
        Reversible {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds + ["taken_by_text"]))
            }
        } down: {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds))
            }
        }
    }

    static let kinds = AddHandoverToIncidentEntries.kinds + ["handed_over"]

    private static func check(_ kinds: [String]) -> String {
        "kind IN (\(kinds.map { "'\($0)'" }.joined(separator: ", ")))"
    }
}
