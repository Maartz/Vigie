import Roost

struct CreateApiTokens: Migration {
    static let id = "1797240360_create_api_tokens"

    var change: MigrationPlan {
        // An organization's keys to the REST API. The table keeps each token's SHA-256,
        // never the token: Vigie shows it once, when an admin creates it.
        CreateTable("api_tokens") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("organization_id", .uuid).notNull().references("organizations")
            table.column("name", .text).notNull()
            table.column("access", .text).notNull()
            table.column("token_hash", .text).notNull()
            // "vig_AbCd1234": enough to recognize the token in a script, not to use it.
            table.column("prefix", .text).notNull()
            table.column("created_by", .uuid).notNull().references("users")
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.column("last_used_at", .timestamptz)
            table.column("revoked_at", .timestamptz)
            table.check("api_tokens_access_check", sql: "access IN ('read', 'write')")
        }
        CreateIndex("api_tokens_hash_index", on: "api_tokens", columns: ["token_hash"]).unique()
        CreateIndex("api_tokens_organization_index", on: "api_tokens", columns: ["organization_id"])
    }
}
