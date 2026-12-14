import Roost

struct CreateAuditEvents: Migration {
    static let id = "1797192540_create_audit_events"

    var change: MigrationPlan {
        CreateTable("audit_events") { table in
            table.column("id", .bigint).primaryKey()
            table.column("organization_id", .uuid).notNull().references("organizations")
            table.column("actor_id", .uuid).references("users")
            table.column("actor_email", .text).notNull()
            table.column("action", .text).notNull()
            table.column("subject_type", .text).notNull()
            table.column("subject_id", .text).notNull()
            table.column("details", .text).notNull().default("{}")
            table.column("reason", .text)
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
        }
        CreateIndex("audit_events_organization_index", on: "audit_events", columns: ["organization_id", "id"])

        SQL(
            up: """
            ALTER TABLE audit_events ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
            CREATE FUNCTION audit_events_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
            BEGIN
                RAISE EXCEPTION 'audit_events is append-only';
            END;
            $$;
            CREATE TRIGGER audit_events_append_only BEFORE UPDATE OR DELETE OR TRUNCATE ON audit_events
                FOR EACH STATEMENT EXECUTE FUNCTION audit_events_append_only();
            INSERT INTO audit_events (organization_id, actor_id, actor_email, action, subject_type, subject_id, details, created_at)
            SELECT o.id, u.id, u.email, 'organization.created', 'organization', o.id::text, json_build_object('name', o.name)::text, o.created_at
            FROM memberships m JOIN organizations o ON o.id = m.organization_id JOIN users u ON u.id = m.user_id
            WHERE m.role = 'admin' AND m.invited_by IS NULL;
            """,
            down: """
            DROP TRIGGER audit_events_append_only ON audit_events;
            DROP FUNCTION audit_events_append_only();
            """
        )
    }
}
