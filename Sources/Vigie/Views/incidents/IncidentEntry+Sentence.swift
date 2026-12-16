import Roost

extension IncidentEntry {
    /// What the entry says, in a sentence.
    func sentence(for monitor: Monitor) -> String {
        switch kind {
        case .opened:
            body ?? (monitor.isHeartbeat ? "\(monitor.name) missed its ping." : "\(monitor.name) stopped answering.")
        case .downAgain:
            "\(monitor.name) went down again before the incident closed."
        case .recovered:
            monitor.isHeartbeat ? "\(monitor.name) pinged again." : "\(monitor.name) answers again."
        case .alertDelivered:
            body ?? "Alert delivered."
        case .taken:
            body.map { "Took the incident over from \($0)." } ?? "Took the incident."
        case .takenByText:
            "Took the incident by text."
        case .note:
            body ?? ""
        case .closed:
            "Closed the incident. Cause: \(body ?? "")"
        case .closedUnrecovered:
            "Closed the incident without recovery. Cause: \(body ?? "")"
        case .escalated:
            body ?? "Nobody took the incident in time. Vigie escalated it."
        case .published:
            "Published on the status page: \(body ?? "")"
        case .handedOver:
            "Handed the incident to \(body ?? "a teammate")."
        }
    }
}
