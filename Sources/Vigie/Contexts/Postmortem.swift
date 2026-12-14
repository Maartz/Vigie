import Roost

/// What a closed incident leaves behind: its summary, its cause and its timeline, as a
/// page to print and as a Markdown file. Times are in UTC.
struct Postmortem: Sendable {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    let closer: String
    let closedAt: Date
    let cause: String

    /// nil while the incident is open: a post-mortem needs its cause.
    init?(room: IncidentRoom) {
        guard let closedAt = room.incident.closedAt else { return nil }
        incident = room.incident
        monitor = room.monitor
        entries = room.entries
        closer = room.closer ?? "Vigie"
        self.closedAt = closedAt
        cause = room.incident.cause ?? ""
    }

    var title: String {
        "\(monitor.name) incident"
    }

    var filename: String {
        "\(monitor.name.slug)-incident-\(UTC.day(incident.startedAt)).md"
    }

    var outages: [DateInterval] {
        IncidentLog.outages(in: entries, until: closedAt)
    }

    /// "12 min", or "15 min over 2 outages" after a relapse.
    var downtime: String {
        let outages = outages
        let total = outages.reduce(0) { $0 + $1.duration }.spoken
        return outages.count > 1 ? "\(total) over \(outages.count) outages" : total
    }

    var started: String {
        UTC.minute(incident.startedAt) + " UTC"
    }

    var recovered: String {
        incident.endedAt.map { UTC.minute($0) + " UTC" } ?? "Never: closed while still down"
    }

    var closed: String {
        "\(UTC.minute(closedAt)) UTC by \(closer)"
    }

    /// Who had the incident, in turn.
    var takers: String {
        let takers = entries.filter { $0.kind == .taken }.map(\.authorEmail)
        return takers.isEmpty ? "Nobody" : takers.joined(separator: ", then ")
    }

    /// Everyone who wrote in the room, once each, in order, with their role.
    var participants: [String] {
        var seen = Set<String>()
        return entries.filter { !$0.byVigie && seen.insert($0.authorEmail).inserted }.map(Self.signature)
    }

    var alertsDelivered: Int {
        entries.filter { $0.kind == .alertDelivered }.count
    }

    struct Line: Sendable {
        let time: String
        let author: String
        let text: String
    }

    var timeline: [Line] {
        entries.map { Line(time: UTC.minute($0.createdAt), author: Self.signature($0), text: $0.sentence(for: monitor)) }
    }

    /// "rex@acme.test (Responder, external)", or "Vigie".
    static func signature(_ entry: IncidentEntry) -> String {
        guard let role = entry.authorRole else { return entry.authorEmail }
        return "\(entry.authorEmail) (\(role.rawValue.capitalized)\(entry.authorExternal ? ", external" : ""))"
    }

    func markdown(exportedAt: Date = .now) -> String {
        var lines = [
            "# Post-mortem: \(title)", "",
            "- **Monitor:** \(monitor.name), \(monitor.target)",
            "- **Started:** \(started)",
            "- **Recovered:** \(recovered)",
            "- **Down for:** \(downtime)",
            "- **Closed:** \(closed)",
            "- **Taken by:** \(takers)",
            "- **Alerts delivered:** \(alertsDelivered)",
            "", "## Cause", "", cause, "",
        ]
        if !participants.isEmpty {
            lines += ["## Who took part", ""] + participants.map { "- \($0)" } + [""]
        }
        lines += ["## Timeline (UTC)", ""]
        for line in timeline {
            // A note's own lines stay inside its item.
            let text = line.text.split(separator: "\n", omittingEmptySubsequences: false).joined(separator: "\n  ")
            lines.append("- **\(line.time)** \(line.author): \(text)")
        }
        lines += ["", "_Exported from Vigie on \(UTC.minute(exportedAt)) UTC._", ""]
        return lines.joined(separator: "\n")
    }
}
