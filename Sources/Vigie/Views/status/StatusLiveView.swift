import Roost

@ESWTemplate("status.live.hesw")
struct StatusLiveView {
    let page: StatusPage
    var form = FormValues([:])
    var notice: String? = nil

    var monitors: [MonitorHistory] {
        page.monitors
    }

    var brand: String {
        "\(page.organization.name) status"
    }

    var ongoing: [StatusPage.PublicIncident] {
        page.ongoing
    }

    var past: [StatusPage.PublicIncident] {
        page.past
    }

    func incidentTitle(_ item: StatusPage.PublicIncident) -> String {
        "\(item.monitor.publicTitle) incident"
    }

    /// "Started 2026-12-14 09:33 UTC", or when it was resolved.
    func incidentTime(_ item: StatusPage.PublicIncident) -> String {
        if let resolved = item.resolvedAt {
            return "Resolved \(UTC.minute(resolved)) UTC, after \(item.incident.startedAt.elapsed(until: resolved))"
        }
        return "Started \(UTC.minute(item.incident.startedAt)) UTC"
    }

    func stageClass(_ item: StatusPage.PublicIncident) -> String {
        "stage \(item.stage.rawValue)"
    }

    func when(_ update: StatusUpdate) -> String {
        UTC.minute(update.createdAt) + " UTC"
    }

    var down: [MonitorHistory] {
        monitors.filter { $0.monitor.lastStatus == "down" }
    }

    var inMaintenance: [MonitorHistory] {
        monitors.filter { $0.monitor.lastStatus == Check.maintenance }
    }

    /// Up, or not checked yet.
    var operational: [MonitorHistory] {
        monitors.filter { $0.monitor.lastStatus != "down" && $0.monitor.lastStatus != Check.maintenance }
    }

    private var upCount: Int {
        monitors.filter { $0.monitor.lastStatus == "up" }.count
    }

    /// A long page lists the services that work as names in a grid, under those that don't.
    var compact: Bool {
        monitors.count > 12
    }

    /// The rows with their bars: down first, then in maintenance, then the rest.
    var rows: [MonitorHistory] {
        compact ? down + inMaintenance : down + inMaintenance + operational
    }

    var grid: [MonitorHistory] {
        compact ? operational : []
    }

    var rowsTitle: String {
        compact ? "Affected now" : "Services"
    }

    var gridTitle: String {
        operational.count == 1 ? "1 service operational" : "\(operational.count) services operational"
    }

    func gridClass(_ item: MonitorHistory) -> String {
        item.monitor.lastStatus ?? "pending"
    }

    var heroClass: String {
        down.isEmpty ? "status-hero" : "status-hero down"
    }

    var kicker: String {
        if monitors.isEmpty {
            return "No monitors yet"
        }
        if !down.isEmpty {
            return down.count == monitors.count ? "Major outage" : "Partial outage"
        }
        if !inMaintenance.isEmpty {
            return "Scheduled maintenance"
        }
        return upCount == 0 ? "Starting" : "All systems operational"
    }

    var headline: String {
        if monitors.isEmpty {
            return "Nothing is watched here yet."
        }
        if down.isEmpty && inMaintenance.isEmpty && upCount == 0 {
            return "Waiting for the first checks."
        }
        var sentences: [String] = []
        if !down.isEmpty {
            sentences.append(down.count == 1 ? "\(down[0].monitor.publicTitle) is down." : "\(down.count) services are down.")
        }
        if !inMaintenance.isEmpty {
            sentences.append(inMaintenance.count == 1
                ? "\(inMaintenance[0].monitor.publicTitle) is in scheduled maintenance."
                : "\(inMaintenance.count) services are in scheduled maintenance.")
        }
        if sentences.isEmpty {
            return "Everything is up."
        }
        // "Everything else" only when it is true: no service left unchecked.
        if upCount > 0, upCount + down.count + inMaintenance.count == monitors.count {
            sentences.append("Everything else is up.")
        }
        return sentences.joined(separator: " ")
    }

    var summary: String {
        if down.count == 1, let since = down[0].downSince {
            return "Down for \(since.elapsed). This page updates on its own when it recovers."
        }
        return down.isEmpty ? "Checked every minute. This page updates on its own." : "This page updates on its own when they recover."
    }

    /// How long it has been down; a check that failed on a site still up isn't an outage.
    func detail(_ item: MonitorHistory) -> String {
        switch item.monitor.lastStatus {
        case "down": item.downSince.map { "for " + $0.elapsed } ?? ""
        case nil: "No data yet"
        default: item.monitor.lastLatencyMs.map { "\($0) ms" } ?? ""
        }
    }
}
