import Roost

@ESWTemplate("index.live.hesw")
struct MonitorsLiveView {
    let monitors: [MonitorHistory]
    let form: FormValues
    let organizationId: UUID
    /// Admins and responders change monitors; observers only read.
    var canManage = false

    var down: [MonitorHistory] {
        monitors.filter { $0.monitor.lastStatus == "down" }
    }

    var upCount: Int {
        monitors.filter { $0.monitor.lastStatus == "up" }.count
    }

    var subtitle: String {
        switch monitors.count {
        case 0: "Nothing watched yet"
        case 1: "1 site, checked every minute"
        default: "\(monitors.count) sites, checked every minute"
        }
    }

    var averageLatency: String? {
        let latencies = monitors.compactMap(\.monitor.lastLatencyMs)
        return latencies.isEmpty ? nil : "avg \(latencies.reduce(0, +) / latencies.count) ms"
    }

    func latency(_ item: MonitorHistory) -> String {
        item.monitor.lastLatencyMs.map { "\($0) ms " } ?? "-"
    }

    func since(_ item: MonitorHistory) -> String {
        item.downSince.map { "since" + $0.formatted(date: .omitted, time: .shortened) } ?? ""
    }
}
