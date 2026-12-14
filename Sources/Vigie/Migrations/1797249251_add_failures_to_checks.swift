import Roost

struct AddFailuresToChecks: Migration {
    static let id = "1797249251_add_failures_to_checks"

    var change: MigrationPlan {
        // Why a check failed, such as "Timeout after 10 s" or "HTTP 503"; NULL when it
        // answered. The monitor keeps its last one, for the list.
        AlterTable("checks") { table in
            table.add("failure", .text)
        }
        AlterTable("monitors") { table in
            table.add("last_failure", .text)
        }
    }
}
