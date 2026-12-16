// swiftformat: disable unusedArguments

import Roost

/// A monitor's row in the list: its state, why it's down, who has its incident, its last
/// 30 checks with their latency, its uptime over the hour.
struct MonitorRow: ESWComponent {
    struct Model: Sendable {
        let item: MonitorHistory
        /// Its incident on the rail, while it's down.
        let ticket: NowRail.Ticket?
        /// The line under its name.
        let why: String
        /// When its maintenance window ends.
        let maintenanceEnd: Date?
        /// The reader, so that their own incidents say "You".
        let reader: UUID?

        var monitor: Monitor {
            item.monitor
        }

        /// down, maintenance, pending or up.
        var state: String {
            item.monitor.lastStatus ?? "pending"
        }

        var glyph: String {
            state == Check.maintenance ? "g maint" : "g \(state)"
        }

        /// For a screen reader, before its name: the glyph says it to the eye.
        var stateLabel: String {
            switch state {
            case "down": "Down:"
            case Check.maintenance: "In maintenance:"
            case "pending": "Not checked yet:"
            default: "Up:"
            }
        }

        var rowClass: String {
            state == "down" ? "row is-down" : "row"
        }

        var whyClass: String {
            switch state {
            case Check.maintenance: "why hold"
            case "pending": "why wait"
            default: "why"
            }
        }

        var hasWhy: Bool {
            !why.isEmpty && state != Check.maintenance
        }

        var inMaintenance: Bool {
            state == Check.maintenance
        }

        /// A URL without its scheme; the full one is its title.
        var shortTarget: String {
            monitor.isHeartbeat ? monitor.target
                : monitor.target.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        }

        /// Its last latency; a site that's down has none, its reason says why.
        var latency: String {
            guard state != "down" else { return "—" }
            return monitor.lastLatencyMs.map { "\($0) ms" } ?? "—"
        }

        var uptimeClass: String {
            state == "down" ? "num c-up bad" : "num c-up"
        }

        // MARK: Who has it

        var incidentPath: String {
            ticket.map { "/incidents/\($0.incident.id)" } ?? ""
        }

        var owned: Bool {
            ticket?.assignee != nil
        }

        var unowned: Bool {
            ticket?.isUnowned == true
        }

        /// "You", or their name.
        var owner: String {
            guard let assignee = ticket?.assignee else { return "" }
            return assignee.id == reader ? "You" : assignee.displayName
        }

        var initials: String {
            ticket?.assignee?.initials ?? "?"
        }

        var takenAt: Date? {
            ticket?.takenAt
        }

        var escalatesAt: Date? {
            ticket?.escalatesAt
        }

        /// "Paged Rex Alvarez", or "Nobody yet" when Vigie paged nobody.
        var nobody: String {
            ticket?.paged.map { "Paged \($0)" } ?? "Nobody yet"
        }

        var escalated: Bool {
            ticket?.escalated == true
        }

        /// How much of the fuse has burnt, from the opening to the admins' alert, as the
        /// rail's script goes on burning it.
        var fuseStyle: String {
            guard let ticket, let due = ticket.escalatesAt else { return "" }
            let span = due.timeIntervalSince(ticket.incident.startedAt)
            let burnt = span > 0 ? Date.now.timeIntervalSince(ticket.incident.startedAt) / span : 1
            return "--burnt: " + String(format: "%.3f", min(1, max(0, burnt)))
        }

        var fuseStart: String {
            ticket.map { String(Int($0.incident.startedAt.timeIntervalSince1970 * 1000)) } ?? ""
        }

        var fuseEnd: String {
            ticket?.escalatesAt.map { String(Int($0.timeIntervalSince1970 * 1000)) } ?? ""
        }

        func iso(_ date: Date?) -> String {
            date?.formatted(.iso8601) ?? ""
        }

        func utc(_ date: Date?) -> String {
            date.map { UTC.clock($0) } ?? ""
        }
    }

    static func render(row: Model, manage: Bool = false) -> ESWLiveRender {
        let monitor = row.monitor
        let id = "monitor-\(monitor.id)"
        let peek = "/monitors?peek=\(monitor.id)"
        let page = "/monitors/\(monitor.id)"
        let edit = "/monitors?edit=\(monitor.id)"
        let archive = "/monitors?archive=\(monitor.id)"
        let editLabel = "Edit \(monitor.name)"
        let archiveLabel = "Archive \(monitor.name)"
        let checks = row.item.checks
        let heartbeat = monitor.isHeartbeat
        return #live("""
        <tr id={id} class={row.rowClass}>
            <th scope="row" class="c-name">
                <div class="mon"><span class={row.glyph} aria-hidden="true"></span><span class="visually-hidden">{row.stateLabel}</span>
                    <div class="mon-t">
                        <p class="l1"><a class="mon-name" href={peek} data-page={page} esw-patch>{monitor.name}</a><span class="tgt" title={monitor.target}>{row.shortTarget}</span></p>
                        <p :if={row.hasWhy} class={row.whyClass}>{row.why}</p>
                        <p :if={row.inMaintenance} class="why hold">In maintenance<span :if={row.maintenanceEnd != nil}> until <time datetime={row.iso(row.maintenanceEnd)} data-local="time">{row.utc(row.maintenanceEnd)}</time></span></p>
                    </div>
                </div>
            </th>
            <td class="c-who">
                <a :if={row.owned} class="who" href={row.incidentPath}><span class="av" aria-hidden="true">{row.initials}</span><span class="who-t"><b>{row.owner}</b><span :if={row.takenAt != nil}>Took it at <time datetime={row.iso(row.takenAt)} data-local="time">{row.utc(row.takenAt)}</time></span></span></a>
                <a :if={row.unowned} class="who unowned" href={row.incidentPath} style={row.fuseStyle} data-fuse-start={row.fuseStart} data-fuse-end={row.fuseEnd}><b>{row.nobody}</b><span :if={row.escalatesAt != nil} class="mini-fuse" aria-hidden="true"></span><span :if={row.escalatesAt != nil}>Escalates at <time datetime={row.iso(row.escalatesAt)} data-local="time">{row.utc(row.escalatesAt)}</time></span><span :if={row.escalated}>Escalated</span></a>
            </td>
            <td class="c-spark"><div class="checks"><.spark checks={checks} heartbeat={heartbeat} /><span class="lat">{row.latency}</span></div></td>
            <td class={row.uptimeClass}>{row.item.uptimeText}</td>
            <td class="c-act">
                <div class="acts" :if={manage}>
                    <a class="btn icon" href={edit} esw-patch aria-label={editLabel}><.icon name="pencil" /></a>
                    <a class="btn icon" href={archive} esw-patch aria-label={archiveLabel}><.icon name="archive" /></a>
                </div>
            </td>
        </tr>
        """)
    }
}

/// The last 30 checks, oldest on the left. An answer is as tall as it was slow, a failure
/// fills the height in red, a failure during maintenance is a hollow blue bar, and a slot
/// without a check yet is a baseline. A heartbeat's pings have no latency: one height.
struct Spark: ESWComponent {
    struct Bar: Sendable {
        let id: String
        let kind: String
        let style: String
    }

    static let slots = 30

    static func bars(_ checks: [Check], heartbeat: Bool) -> [Bar] {
        let recent = Array(checks.suffix(slots))
        let empty = (0 ..< (slots - recent.count)).map { Bar(id: "empty-\($0)", kind: "p", style: "") }
        return empty + recent.map { check in
            switch check.status {
            case "down": Bar(id: check.id.uuidString, kind: "d", style: "")
            case Check.maintenance: Bar(id: check.id.uuidString, kind: "m d", style: "")
            default:
                Bar(id: check.id.uuidString, kind: "", style: "--h: " + String(format: "%.2f", height(heartbeat ? nil : check.latencyMs)))
            }
        }
    }

    /// 400 ms reaches three quarters of the height; a heartbeat's ping sits at .42.
    static func height(_ latency: Int?) -> Double {
        guard let latency else { return 0.42 }
        return min(0.78, max(0.22, Double(latency) / 400 * 0.78))
    }

    static func render(checks: [Check], heartbeat: Bool = false) -> ESWLiveRender {
        let bars = bars(checks, heartbeat: heartbeat)
        let recent = checks.suffix(slots)
        let up = recent.filter { $0.status == "up" }.count
        let maintenance = recent.filter { $0.status == Check.maintenance }.count
        let label = recent.isEmpty ? "No checks yet"
            : "\(up) of \(recent.count - maintenance) checks up" + (maintenance > 0 ? ", \(maintenance) failed during maintenance" : "")
        return #live("""
        <div class="spark" role="img" aria-label={label}><i :for={bar in bars} :key={bar.id} class={bar.kind} style={bar.style}></i></div>
        """)
    }
}
