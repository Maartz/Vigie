import Roost

struct AddHandoverToIncidentEntries: Migration {
    static let id = "1797269218_add_handover_to_incident_entries"

    static let kinds = CreateStatusUpdates.kinds + ["published"]

    var change: MigrationPlan {
        // A member who acts hands the incident to another: the feed says to whom.
        // Rolling back fails once a feed holds a hand-over: the table is append-only.
        Reversible {
            AlterTable("incident_entries") { table in
                table.dropConstraint("incident_entries_kind_check")
                table.check("incident_entries_kind_check", sql: Self.check(Self.kinds + ["handed_over"]))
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
