import Roost

struct AddNames: Migration {
    static let id = "1797269219_add_names"

    var change: MigrationPlan {
        // What pages call someone: their name, or their email until they give one.
        AlterTable("users") { table in
            table.add("name", .text)
        }
        // The author's name as it was, like their email and role. Adding a column updates
        // no row: the append-only trigger doesn't fire.
        AlterTable("incident_entries") { table in
            table.add("author_name", .text)
        }
    }
}
