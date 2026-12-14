import Roost

@ESWTemplate("badge.hesw")
struct BadgeView {
    let history: MonitorHistory

    var label: String {
        history.monitor.name
    }

    var value: String {
        guard let status = history.monitor.lastStatus else { return "Pending" }
        return history.uptime.map { "\(status) \(($0 * 10).rounded() / 10)%" } ?? status
    }

    var color: String {
        switch history.monitor.lastStatus {
        case "up": "#15803D"
        case "down": "#C2410C"
        case Check.maintenance: "#3B5BDB"
        default: "#6B7280"
        }
    }

    var labelWidth: Int {
        label.count * 7 + 10
    }

    var valueWidth: Int {
        value.count * 7 + 10
    }
}
