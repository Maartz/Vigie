import Roost

@ESWTemplate("status.live.hesw")
struct StatusLiveView {
    let monitors: [MonitorHistory]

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
