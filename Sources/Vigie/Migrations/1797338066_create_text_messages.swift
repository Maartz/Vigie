import Roost

struct CreateTextMessages: Migration {
    static let id = "1797338066_create_text_messages"

    var change: MigrationPlan {
        CreateTable("text_messages") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("direction", .text).notNull()
            table.column("phone", .text).notNull()
            table.column("body", .text).notNull()
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.check("text_messages_direction_check", sql: "direction IN ('out', 'in')")
        }

        CreateIndex("text_messages_created_index", on: "text_messages", columns: ["created_at"])
    }
}
