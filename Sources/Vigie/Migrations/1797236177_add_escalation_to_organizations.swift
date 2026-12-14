import Roost

struct AddEscalationToOrganizations: Migration {
    static let id = "1797236177_add_escalation_to_organizations"

    static let kinds = ["opened", "down_again", "recovered", "alert_delivered", "taken", "note", "closed", "closed_unrecovered"]

    var change: MigrationPlan {
        // Minutes an incident nobody takes waits before Vigie alerts the admins; NULL never
        // does. Existing organizations start at 15.
        AlterTable("organizations") { table in
            table.add("escalation_minutes", .integer).default(15)
            table.check("organizations_escalation_minutes_check", sql: "escalation_minutes BETWEEN 1 AND 1440")
        }

        // Rolling back fails once a feed holds an escalation: the table is append-only.
        Reversible {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds + ["escalated"]))
            }
        } down: {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds))
            }
        }
    }

    private static func check(_ kinds: [String]) -> String {
        "kind IN (\(kinds.map { "'\($0)'" }.joined(separator: ", ")))"
    }
}
