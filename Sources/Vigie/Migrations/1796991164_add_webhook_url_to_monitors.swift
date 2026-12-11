import Roost

struct AddWebhookUrlToMonitors: Migration {
    static let id = "1796991164_add_webhook_url_to_monitors"

    var change: MigrationPlan {
        get {
            // Add operations here, such as AlterTable, CreateIndex or SQL(up:down:).
            // Spectro's migration guide lists them all:
            // https://github.com/roost-framework/Spectro/blob/main/docs/MIGRATIONS.md
        }
    }
}
