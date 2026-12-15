import Roost

/// The monitors Vigie no longer checks, the last archived first: who archived each one,
/// when and why. Their pages keep their history.
@ESWTemplate("archived.esw")
struct ArchivedView {
    let rows: [ArchivedMonitor]
    let pagination: Pagination

    var subtitle: String {
        let count = pagination.total == 1 ? "1 monitor" : "\(pagination.total) monitors"
        return "\(count). Vigie no longer checks them; their pages, incidents and reports keep their history."
    }

    func archivedOn(_ row: ArchivedMonitor) -> String {
        (row.monitor.archivedAt ?? .now).formatted(date: .abbreviated, time: .omitted)
    }

    func iso(_ row: ArchivedMonitor) -> String {
        (row.monitor.archivedAt ?? .now).formatted(.iso8601)
    }

    func by(_ row: ArchivedMonitor) -> String {
        row.archival?.actorEmail ?? "Unknown"
    }

    func reason(_ row: ArchivedMonitor) -> String {
        row.archival?.reason ?? ""
    }
}
