import Roost

/// The email a member gets when another hands them an incident.
struct HandoverMail {
    let subject: String
    let body: String

    init(incident: Incident, monitor: Monitor, from giver: User, note: String) throws {
        let link = try Roost.url("/incidents/\(incident.id)")
        let state = incident.isRecovered
            ? "It answers again since \(UTC.minute(incident.endedAt ?? .now)) UTC; the incident waits to be closed."
            : "It has been down since \(UTC.minute(incident.startedAt)) UTC."
        subject = "\(giver.displayName) handed you the \(monitor.name) incident"
        body = """
        \(giver.displayName) handed you the \(monitor.name) incident (\(monitor.target)). It's yours now.

        \(state)
        \(note.isEmpty ? "" : "\nTheir note:\n\(note)\n")
        War room: \(link)
        """
    }
}
