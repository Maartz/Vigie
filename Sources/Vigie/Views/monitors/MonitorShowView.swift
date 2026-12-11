import Roost

@ESWTemplate("show.esw")
struct MonitorShowView {
    let monitor: Monitor
    let incidents: [Incident]

    var badgePath: String {
        "/badge/\(monitor.id)"
    }

    var badgeMarkdown: String {
        "![\(monitor.name)](\((try? Roost.url(badgePath)) ?? badgePath))"
    }

    var lastChecked: String {
        monitor.lastCheckedAt.map { $0.elapsed + " ago" } ?? "Not yet"
    }

    var latency: String {
        monitor.lastLatencyMs.map { "\($0) ms" } ?? "—"
    }

    var watchingSince: String {
        monitor.createdAt.formatted(date: .abbreviated, time: .omitted)
    }

    func started(_ incident: Incident) -> String {
        incident.startedAt.formatted(date: .abbreviated, time: .shortened)
    }

    func lasted(_ incident: Incident) -> String {
        incident.endedAt.map { incident.startedAt.elapsed(until: $0) } ?? "Ongoing"
    }
}

