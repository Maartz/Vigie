import Roost

struct CreateInvitations: Migration {
    static let id = "1797195454_create_invitations"

    var change: MigrationPlan {
        CreateTable("invitations") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("organization_id", .uuid).notNull().references("organizations")
            table.column("email", .text).notNull()
            table.column("role", .text).notNull()
            table.column("external", .boolean).notNull().default(false)
            table.column("token_hash", .text).notNull()
            table.column("invited_by", .uuid).notNull().references("users")
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.column("expires_at", .timestamptz).notNull()
            table.column("accepted_at", .timestamptz)
            table.column("revoked_at", .timestamptz)
            table.check("invitations_role_check", sql: "role IN ('admin', 'responder', 'observer')")
            table.check("invitations_admin_internal_check", sql: "NOT (role = 'admin' AND external)")
        }
        CreateIndex("invitations_token_hash_index", on: "invitations", columns: ["token_hash"]).unique()
        // One open invitation per email and organization: inviting again replaces it.
        CreateIndex("invitations_open_index", on: "invitations", columns: ["organization_id", "email"])
            .unique()
            .whereSQL("accepted_at IS NULL AND revoked_at IS NULL")
    }
}
