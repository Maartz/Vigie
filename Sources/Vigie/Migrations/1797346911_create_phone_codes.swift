import Roost

struct CreatePhoneCodes: Migration {
    static let id = "1797346911_create_phone_codes"

    var change: MigrationPlan {
        CreateTable("phone_codes") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("user_id", .uuid).notNull().references("users", onDelete: .cascade)
            table.column("phone", .text).notNull()
            table.column("hashed_code", .text).notNull()
            table.column("expires_at", .timestamptz).notNull()
            table.column("attempts", .bigint).notNull().default(0)
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
        }
        CreateIndex("phone_codes_user_id_index", on: "phone_codes", columns: ["user_id"]).unique()
    }
}
