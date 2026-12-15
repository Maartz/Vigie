import Roost

struct CreateFollowUps: Migration {
    static let id = "1797270651_create_follow_ups"

    var change: MigrationPlan {
        // What the incident did to customers, written once the room closed, for its
        // post-mortem; the cause stays in the feed.
        AlterTable("incidents") { table in
            table.add("impact", .text)
        }
        // What a closed incident leaves to do, each with who does it, ticked once done.
        CreateTable("follow_ups") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("incident_id", .uuid).notNull().references("incidents")
            table.column("title", .text).notNull()
            table.column("owner_id", .uuid).references("users")
            table.column("created_by", .uuid).notNull().references("users")
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.column("done_at", .timestamptz)
            table.column("done_by", .uuid).references("users")
            table.check("follow_ups_title_check", sql: "char_length(title) BETWEEN 1 AND 200")
        }
        CreateIndex("follow_ups_incident_index", on: "follow_ups", columns: ["incident_id", "created_at"])
    }
}
