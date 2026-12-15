import Roost

struct AddStatusPageToMonitors: Migration {
    static let id = "1797269220_add_status_page_to_monitors"

    var change: MigrationPlan {
        // What the public status page shows of a monitor: whether it's there at all, and the
        // name customers read, when the team's own name for it isn't for them.
        // on_status_page is NULL for "shown", as before the column: a form that leaves it out
        // changes nothing (FRICTIONS #49).
        AlterTable("monitors") { table in
            table.add("on_status_page", .boolean)
            table.add("public_name", .text)
        }
    }
}
