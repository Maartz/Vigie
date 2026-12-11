import Roost

struct AddWebhookUrlToMonitors: Migration {
    static let id = "1796991164_add_webhook_url_to_monitors"

    var change: MigrationPlan {
        AlterTable("monitors") { table in
            table.add("webhook_url", .text)
        }
    }
}
