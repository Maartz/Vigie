import Roost

/// What a closed incident leaves behind, as Google's SRE book lays a post-mortem out: its
/// summary, its impact on customers, its cause, what it leaves to do, and its timeline; as
/// a page to print and as a Markdown file. Times are in UTC.
struct Postmortem: Sendable {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    let closer: String
    let closedAt: Date
    let cause: String
    /// What it did to customers; nil until someone writes it.
    let impact: String?
    let followUps: [IncidentsContext.FollowUpLine]

    /// nil while the incident is open: a post-mortem needs its cause.
    init?(room: IncidentRoom, followUps: [IncidentsContext.FollowUpLine] = []) {
        guard let closedAt = room.incident.closedAt else { return nil }
        incident = room.incident
        monitor = room.monitor
        entries = room.entries
        closer = room.closer ?? "Vigie"
        self.closedAt = closedAt
        cause = room.incident.cause ?? ""
        impact = room.incident.impact
        self.followUps = followUps
    }

    /// "- [x] Alert on the certificate's expiry (Rex Alvarez, done 2026-12-09 10:12 UTC)".
    static func item(_ line: IncidentsContext.FollowUpLine) -> String {
        var details = [line.owner?.displayName ?? "nobody yet"]
        if let doneAt = line.followUp.doneAt {
            details.append("done \(UTC.minute(doneAt)) UTC")
        }
        return "- [\(line.followUp.isDone ? "x" : " ")] \(line.followUp.title) (\(details.joined(separator: ", ")))"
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
        let takers = entries.compactMap { entry in
            switch entry.kind {
            case .taken, .takenByText: entry.authorDisplay
            case .handedOver: entry.body
            default: nil
            }
        }
        return takers.isEmpty ? "Nobody" : takers.joined(separator: ", then ")
    }

    struct Participant: Sendable {
        let name: String?
        let email: String
        let role: String?

        /// "Rex Alvarez, rex@acme.test (Responder)".
        var line: String {
            let who = name.map { "\($0), \(email)" } ?? email
            return role.map { "\(who) (\($0))" } ?? who
        }
    }

    /// Everyone who wrote in the room, once each, in order, with their role.
    var people: [Participant] {
        var seen = Set<String>()
        return entries.filter { !$0.byVigie && seen.insert($0.authorEmail).inserted }.map { entry in
            Participant(name: entry.authorName, email: entry.authorEmail, role: Self.role(of: entry))
        }
    }

    var participants: [String] {
        people.map(\.line)
    }

    var alertsDelivered: Int {
        entries.filter { $0.kind == .alertDelivered }.count
    }

    struct Line: Sendable {
        let time: String
        let author: String
        let text: String
    }

    /// The feed, a line per entry, except a run of alert deliveries: one line names their
    /// recipients, as the war room folds them.
    var timeline: [Line] {
        var lines: [Line] = []
        var start = entries.startIndex
        while start < entries.endIndex {
            let entry = entries[start]
            var end = start + 1
            while entry.kind == .alertDelivered, end < entries.endIndex, entries[end].kind == .alertDelivered {
                end += 1
            }
            let time = UTC.minute(entry.createdAt)
            if end - start > 1 {
                let run = entries[start ..< end]
                lines.append(Line(time: time, author: "Vigie", text: "\(run.count) alerts delivered: " + Self.recipients(run) + "."))
            } else {
                lines.append(Line(time: time, author: Self.signature(entry), text: entry.sentence(for: monitor)))
            }
            start = end
        }
        return lines
    }

    /// "mail to a@x.test, b@x.test; webhook to hooks.slack.com".
    static func recipients(_ run: ArraySlice<IncidentEntry>) -> String {
        var mails: [String] = []
        var webhooks: [String] = []
        for body in run.compactMap(\.body) {
            if body.hasPrefix("Mail delivered to ") {
                mails.append(String(body.dropFirst("Mail delivered to ".count)))
            } else if body.hasPrefix("Webhook delivered to ") {
                webhooks.append(String(body.dropFirst("Webhook delivered to ".count)))
            }
        }
        return [
            mails.isEmpty ? nil : "mail to " + mails.joined(separator: ", "),
            webhooks.isEmpty ? nil : "webhook to " + webhooks.joined(separator: ", "),
        ].compactMap(\.self).joined(separator: "; ")
    }

    /// "Rex Alvarez (Responder, external)", or "Vigie".
    static func signature(_ entry: IncidentEntry) -> String {
        role(of: entry).map { "\(entry.authorDisplay) (\($0))" } ?? entry.authorDisplay
    }

    /// "Responder, external"; nil for Vigie.
    static func role(of entry: IncidentEntry) -> String? {
        entry.authorRole.map { "\($0.rawValue.capitalized)\(entry.authorExternal ? ", external" : "")" }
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
            "", "## Impact", "", impact ?? "_Not written yet._", "",
            "## Cause", "", cause, "",
            "## Follow-ups", "",
        ]
        lines += followUps.isEmpty ? ["_None yet._", ""] : followUps.map(Self.item) + [""]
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
