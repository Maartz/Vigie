import Roost

struct CreateOrganizations: Migration {
    static let id = "1797169550_create_organizations"

    var change: MigrationPlan {
        CreateTable("organizations") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("name", .text).notNull()
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
        }

        CreateTable("memberships") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("organization_id", .uuid).notNull().references("organizations")
            table.column("user_id", .uuid).notNull().references("users")
            table.column("role", .text).notNull()
            table.column("external", .boolean).notNull().default(false)
            table.column("invited_by", .uuid).references("users")
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.column("deactivated_at", .timestamptz)
            table.check("memberships_role_check", sql: "role IN ('admin', 'responder', 'observer')")
            table.check("memberships_admin_internal_check", sql: "NOT (role = 'admin' AND external)")
        }
        CreateIndex("memberships_organization_user_index", on: "memberships", columns: ["organization_id", "user_id"]).unique()

        AlterTable("monitors") { table in
            table.add("organization_id", .uuid).references("organizations")
        }

        SQL(
            up: """
            INSERT INTO organizations (id, name, created_at) SELECT id, email, created_at FROM users;
            INSERT INTO memberships (organization_id, user_id, role) SELECT id, id, 'admin' FROM users;
            UPDATE monitors SET organization_id = user_id;
            """,
            down: "UPDATE monitors SET user_id = organization_id;"
        )

        AlterTable("monitors") { table in
            table.setNotNull("organization_id")
            table.remove("user_id", .uuid)
        }
    }
}
