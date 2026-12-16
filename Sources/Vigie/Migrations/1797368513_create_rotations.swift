import Roost

struct CreateRotations: Migration {
    static let id = "1797368513_create_rotations"

    var change: MigrationPlan {
        CreateTable("rotations") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("organization_id", .uuid).notNull().references("organizations", onDelete: .cascade)
            table.column("cadence", .text).notNull()
            table.column("weekday", .integer)
            table.column("minute", .integer).notNull()
            table.column("time_zone", .text).notNull()
            table.column("starts_at", .timestamptz).notNull()
            table.column("updated_at", .timestamptz).notNull().default(.sql("NOW()"))
            table.check("rotations_cadence_check", sql: "cadence IN ('weekly', 'daily')")
            table.check("rotations_weekday_check", sql: "(cadence = 'daily') = (weekday IS NULL) AND (weekday IS NULL OR weekday BETWEEN 1 AND 7)")
            table.check("rotations_minute_check", sql: "minute BETWEEN 0 AND 1439")
        }
        CreateIndex("rotations_organization_id_index", on: "rotations", columns: ["organization_id"]).unique()

        CreateTable("rotation_members") { table in
            table.column("id", .uuid).primaryKey().default(.sql("gen_random_uuid()"))
            table.column("rotation_id", .uuid).notNull().references("rotations", onDelete: .cascade)
            table.column("user_id", .uuid).notNull().references("users", onDelete: .cascade)
            table.column("position", .integer).notNull()
        }
        CreateIndex("rotation_members_rotation_user_index", on: "rotation_members", columns: ["rotation_id", "user_id"]).unique()
        CreateIndex("rotation_members_rotation_position_index", on: "rotation_members", columns: ["rotation_id", "position"]).unique()
    }
}
