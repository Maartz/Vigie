import Roost

struct AddOnCallChannel: Migration {
    static let id = "1797413793_add_on_call_channel"

    var change: MigrationPlan {
        // A Slack or Discord webhook that hears of handoffs and covers; and whom it last
        // heard was on call, so that each handoff goes out once.
        AlterTable("organizations") { table in
            table.add("on_call_webhook_url", .text)
            table.add("on_call_announced_user_id", .uuid).references("users", onDelete: .setNull)
        }
    }
}
