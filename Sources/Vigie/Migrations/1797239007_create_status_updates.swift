import Roost

struct CreateStatusUpdates: Migration {
    static let id = "1797239007_create_status_updates"

    static let kinds = [
        "opened", "down_again", "recovered", "alert_delivered", "taken", "note", "closed", "closed_unrecovered", "escalated",
    ]

    var change: MigrationPlan {
        // What an organization tells the outside about an incident, on its status page and
        // to its subscribers. Internal notes stay in incident_entries.
        CreateTable("status_updates") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("incident_id", .uuid).notNull().references("incidents")
            table.column("stage", .text).notNull()
            table.column("message", .text).notNull()
            table.column("author_id", .uuid).notNull().references("users")
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.check("status_updates_stage_check", sql: "stage IN ('investigating', 'identified', 'monitoring', 'resolved')")
        }
        CreateIndex("status_updates_incident_index", on: "status_updates", columns: ["incident_id", "created_at"])

        // A visitor who asked for an organization's updates by email. The token is in every
        // mail, for unsubscribing, so the table keeps it as is: it manages the subscription
        // and nothing else. Unsubscribing deletes the row, email included.
        CreateTable("status_subscriptions") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("organization_id", .uuid).notNull().references("organizations")
            table.column("email", .text).notNull()
            table.column("token", .text).notNull()
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.column("confirmed_at", .timestamptz)
        }
        CreateIndex("status_subscriptions_token_index", on: "status_subscriptions", columns: ["token"]).unique()
        CreateIndex("status_subscriptions_email_index", on: "status_subscriptions", columns: ["organization_id", "email"]).unique()

        // Rolling back fails once a feed holds a published update: the table is append-only.
        Reversible {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds + ["published"]))
            }
        } down: {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds))
            }
        }
    }

    private static func check(_ kinds: [String]) -> String {
        "kind IN (\(kinds.map { "'\($0)'" }.joined(separator: ", ")))"
    }
}
