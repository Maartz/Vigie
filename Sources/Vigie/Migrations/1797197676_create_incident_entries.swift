import Roost

struct CreateIncidentEntries: Migration {
    static let id = "1797197676_create_incident_entries"

    var change: MigrationPlan {
        AlterTable("incidents") { table in
            table.add("assignee_id", .uuid).references("users")
            table.add("closed_at", .timestamptz)
            table.add("closed_by", .uuid).references("users")
            table.add("cause", .text)
        }

        AlterTable("monitor_alerts") { table in
            table.add("incident_id", .uuid).references("incidents")
        }

        CreateTable("incident_entries") { table in
            table.column("id", .bigint).primaryKey()
            table.column("incident_id", .uuid).notNull().references("incidents")
            table.column("kind", .text).notNull()
            table.column("body", .text)
            table.column("author_id", .uuid).references("users")
            table.column("author_email", .text).notNull()
            table.column("author_role", .text)
            table.column("author_external", .boolean).notNull().default(false)
            table.column("created_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.check(
                "incident_entries_kind_check",
                sql: "kind IN ('opened', 'down_again', 'recovered', 'alert_delivered', 'taken', 'note', 'closed', 'closed_unrecovered')"
            )
            table.check("incident_entries_role_check", sql: "author_role IN ('admin', 'responder', 'observer')")
        }
        CreateIndex("incident_entries_incident_index", on: "incident_entries", columns: ["incident_id", "id"])

        SQL(
            up: """
            ALTER TABLE incident_entries ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY;
            CREATE FUNCTION incident_entries_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
            BEGIN
                RAISE EXCEPTION 'incident_entries is append-only';
            END;
            $$;
            CREATE TRIGGER incident_entries_append_only BEFORE UPDATE OR DELETE OR TRUNCATE ON incident_entries
                FOR EACH STATEMENT EXECUTE FUNCTION incident_entries_append_only();
            INSERT INTO incident_entries (incident_id, kind, body, author_email, created_at)
                SELECT id, 'opened', 'Opened before the war room', 'Vigie', started_at FROM incidents;
            INSERT INTO incident_entries (incident_id, kind, author_email, created_at)
                SELECT id, 'recovered', 'Vigie', ended_at FROM incidents WHERE ended_at IS NOT NULL;
            UPDATE incidents SET closed_at = NOW(), cause = 'Before the war room' WHERE ended_at IS NOT NULL;
            INSERT INTO incident_entries (incident_id, kind, body, author_email, created_at)
                SELECT id, 'closed', cause, 'Vigie', closed_at FROM incidents WHERE closed_at IS NOT NULL;
            """,
            down: """
            DROP TRIGGER incident_entries_append_only ON incident_entries;
            DROP FUNCTION incident_entries_append_only();
            """
        )
    }
}
