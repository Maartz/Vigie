import Roost

@ESWTemplate("show.live.hesw")
struct MonitorShowView {
    let monitor: Monitor
    let incidents: [Incident]
    let checks: [Check]
    let since: Date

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

    var latencySummary: String {
        let latencies = checks.compactMap(\.latencyMs).sorted()
        guard let peak = latencies.last else { return "No answer yet" }
        return "Median \(latencies[latencies.count / 2]) ms, peak \(peak) ms"
    }

    func started(_ incident: Incident) -> String {
        incident.startedAt.formatted(date: .abbreviated, time: .shortened)
    }

    func lasted(_ incident: Incident) -> String {
        incident.endedAt.map { incident.startedAt.elapsed(until: $0) } ?? "Ongoing"
    }
}
