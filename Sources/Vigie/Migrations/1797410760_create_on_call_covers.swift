import Roost

struct CreateOnCallCovers: Migration {
    static let id = "1797410760_create_on_call_covers"

    var change: MigrationPlan {
        CreateTable("on_call_covers") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("organization_id", .uuid).notNull().references("organizations", onDelete: .cascade)
            table.column("user_id", .uuid).notNull().references("users", onDelete: .cascade)
            table.column("starts_at", .timestamptz).notNull()
            table.column("ends_at", .timestamptz).notNull()
            table.column("created_by", .uuid).references("users", onDelete: .setNull)
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.check("on_call_covers_ends_after_start", sql: "ends_at > starts_at")
        }
        CreateIndex("on_call_covers_organization_ends_index", on: "on_call_covers", columns: ["organization_id", "ends_at"])
    }
}
