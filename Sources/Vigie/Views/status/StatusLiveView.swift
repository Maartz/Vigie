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
        "\(item.monitor.name) incident"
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

    var heroClass: String {
        down.isEmpty ? "status-hero" : "status-hero down"
    }

    var kicker: String {
        if monitors.isEmpty {
            return "No monitors yet"
        }
        if down.isEmpty {
            return "All systems operational"
        }
        return down.count == monitors.count ? "Major outage" : "Partial outage"
    }

    var headline: String {
        if monitors.isEmpty {
            return "Nothing is watched here yet."
        }
        if down.isEmpty {
            return "Everything is up."
        }
        let who = down.count == 1 ? "\(down[0].monitor.name) is down." : "\(down.count) services are down."
        return down.count == monitors.count ? who : who + " Everything else is up."
    }

    var summary: String {
        if down.count == 1, let since = down[0].downSince {
            return "Down for \(since.elapsed). This page updates on its own when it recovers."
        }
        return down.isEmpty ? "Checked every minute. This page updates on its own." : "This page updates on its own when they recover."
    }

    func detail(_ item: MonitorHistory) -> String {
        if let since = item.downSince {
            return "for " + since.elapsed
        }
        return item.monitor.lastLatencyMs.map { "\($0) ms" } ?? ""
    }
}
