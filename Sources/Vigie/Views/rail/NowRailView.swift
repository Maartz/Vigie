import Roost

/// The rail at the top of every page. The layout renders it, and `/rail/stream` again
/// each time an incident changes, outside `conn.render`: its Take button is a plain form
/// that carries the session's CSRF input itself, as `<.form>` can't there.
@ESWTemplate("now_rail.esw")
struct NowRailView {
    let rail: NowRail
    /// The session's CSRF input, as `roost_csrfProtection` assigns it.
    let csrfTag: String
    /// The incident whose war room is open, whose ticket joins the page.
    var here: UUID?
    var now = Date.now

    /// What fits beside the count: four tickets, or three and how many more.
    static let room = 4

    var shown: [NowRail.Ticket] {
        rail.tickets.count <= Self.room ? rail.tickets : Array(rail.tickets.prefix(Self.room - 1))
    }

    var more: [NowRail.Ticket] {
        Array(rail.tickets.dropFirst(shown.count))
    }

    var moreNames: String {
        more.map(\.monitor.name).joined(separator: ", ")
    }

    /// "116 monitors, 3 in maintenance".
    /// "All up", unless a monitor is down with no incident open: its responder closed it
    /// without recovery.
    var calmLabel: String {
        rail.down > 0 ? "\(rail.down) down" : "All up"
    }

    var calmGlyph: String {
        rail.down > 0 ? "g down" : "g up"
    }

    var calmText: String {
        guard rail.monitors > 0 else { return "No monitors yet" }
        if rail.down > 0 { return "No incident open: closed without recovery" }
        let watched = rail.monitors == 1 ? "1 monitor" : "\(rail.monitors) monitors"
        return rail.maintenance > 0 ? "\(watched), \(rail.maintenance) in maintenance" : watched
    }

    func ticketClass(_ ticket: NowRail.Ticket) -> String {
        ticket.incident.id == here ? "ticket here" : "ticket"
    }

    func current(_ ticket: NowRail.Ticket) -> String {
        ticket.incident.id == here ? "page" : "false"
    }

    /// Why it's down, as its last check said.
    func why(_ ticket: NowRail.Ticket) -> String {
        ticket.monitor.lastFailure ?? (ticket.monitor.isHeartbeat ? "No ping" : "Not answering")
    }

    /// "You", or the part of the email before the @.
    /// "Paged Rex Alvarez", or "Nobody yet" when Vigie paged nobody.
    func nobody(_ ticket: NowRail.Ticket) -> String {
        ticket.paged.map { "Paged \($0)" } ?? "Nobody yet"
    }

    func who(_ person: Person) -> String {
        person.id == rail.reader ? "You" : person.shortName
    }

    func initials(_ person: Person) -> String {
        person.initials
    }

    /// How long it has been down, as the browser goes on counting it: "03:13", "1:04:15".
    func clock(_ ticket: NowRail.Ticket) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(ticket.incident.startedAt)))
        let (hours, minutes, rest) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        let two = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(two(minutes)):\(two(rest))" : "\(two(minutes)):\(two(rest))"
    }

    /// How much of the fuse has burnt, from the opening to the admins' alert.
    func burnt(_ ticket: NowRail.Ticket, _ due: Date) -> String {
        let span = due.timeIntervalSince(ticket.incident.startedAt)
        let share = span > 0 ? now.timeIntervalSince(ticket.incident.startedAt) / span : 1
        return String(format: "%.3f", min(1, max(0, share)))
    }

    func ms(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970 * 1000)
    }

    func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    var utcNow: String {
        UTC.clock(now)
    }

    func utc(_ date: Date) -> String {
        UTC.clock(date)
    }
}
