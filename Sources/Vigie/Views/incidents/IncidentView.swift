import Roost

@ESWTemplate("incident.live.hesw")
struct IncidentView {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    let assignee: String?
    let closer: String?
    /// The reader.
    let me: Member
    var closeForm: FormValues? = nil
    var noteForm = FormValues([:])
    var problem: String? = nil

    init(room: IncidentRoom, me: Member) {
        incident = room.incident
        monitor = room.monitor
        entries = room.entries
        assignee = room.assignee
        closer = room.closer
        self.me = me
    }

    /// A responder, in an incident that isn't closed.
    var canAct: Bool {
        me.can(.actOnIncident) && !incident.isClosed
    }

    var isMine: Bool {
        incident.assigneeId == me.user.id
    }

    var stateName: String {
        incident.isClosed ? "Closed" : incident.isRecovered ? "Recovered" : "Ongoing"
    }

    var stateClass: String {
        incident.isClosed ? "pill" : incident.isRecovered ? "pill up" : "pill down"
    }

    /// "Started Dec 13, 2026 at 9:04 PM · down for 12 min".
    var summary: String {
        let started = "Started " + incident.startedAt.formatted(date: .abbreviated, time: .shortened)
        guard let ended = incident.endedAt else { return "\(started) · down for \(incident.startedAt.elapsed)" }
        return "\(started) · down for \(incident.startedAt.elapsed(until: ended))"
    }

    var assigneeText: String {
        if isMine { return "You have this incident." }
        return assignee.map { "\($0) has this incident." } ?? "Nobody has taken this incident yet."
    }

    var takeLabel: String {
        assignee.map { "Take over from \($0)" } ?? "Take the incident"
    }

    var closeLabel: String {
        incident.isRecovered ? "Close" : "Close without recovery"
    }

    var closeTitle: String {
        incident.isRecovered ? "Close the incident" : "Close without recovery?"
    }

    var closeButtonClass: String {
        incident.isRecovered ? "btn primary" : "btn danger"
    }

    var closePath: String {
        "/incidents/\(incident.id)?close"
    }

    var roomPath: String {
        "/incidents/\(incident.id)"
    }

    var closeValues: FormValues {
        closeForm ?? FormValues([:])
    }

    /// The rules that refused the closing, such as another responder closing it first.
    var closeRefusals: [String] {
        closeValues.errors.modelErrors
    }

    /// "Closed Dec 13, 2026 at 9:30 PM by rex@acme.test."
    var closedNote: String {
        let when = (incident.closedAt ?? .now).formatted(date: .abbreviated, time: .shortened)
        return "Closed \(when) by \(closer ?? "Vigie")."
    }

    var cause: String {
        incident.cause ?? ""
    }

    func time(_ entry: IncidentEntry) -> String {
        entry.createdAt.formatted(date: .abbreviated, time: .shortened)
    }

    func timestamp(_ entry: IncidentEntry) -> String {
        entry.createdAt.ISO8601Format()
    }

    func roleName(_ entry: IncidentEntry) -> String {
        entry.authorRole?.rawValue.capitalized ?? ""
    }

    func roleClass(_ entry: IncidentEntry) -> String {
        "role \(entry.authorRole?.rawValue ?? "")"
    }

    func entryClass(_ entry: IncidentEntry) -> String {
        entry.byVigie ? "entry vigie" : entry.kind == .note ? "entry note" : "entry action"
    }

    /// What the entry says, in a sentence.
    func text(_ entry: IncidentEntry) -> String {
        switch entry.kind {
        case .opened:
            entry.body ?? (monitor.isHeartbeat ? "\(monitor.name) missed its ping." : "\(monitor.name) stopped answering.")
        case .downAgain:
            "\(monitor.name) went down again before the incident closed."
        case .recovered:
            monitor.isHeartbeat ? "\(monitor.name) pinged again." : "\(monitor.name) answers again."
        case .alertDelivered:
            entry.body ?? "Alert delivered."
        case .taken:
            entry.body.map { "Took the incident over from \($0)." } ?? "Took the incident."
        case .note:
            entry.body ?? ""
        case .closed:
            "Closed the incident. Cause: \(entry.body ?? "")"
        case .closedUnrecovered:
            "Closed the incident without recovery. Cause: \(entry.body ?? "")"
        }
    }
}
