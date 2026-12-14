import Roost

@ESWTemplate("incident.live.hesw")
struct IncidentView {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    let assignee: String?
    let closer: String?
    let escalatesAt: Date?
    let lastStage: StatusUpdate.Stage?
    let subscribers: Int
    /// The reader.
    let me: Member
    var closeForm: FormValues? = nil
    var noteForm = FormValues([:])
    /// The public update's form; nil shows it with the stage that likely comes next.
    var publicForm: FormValues? = nil
    var problem: String? = nil

    init(room: IncidentRoom, me: Member) {
        incident = room.incident
        monitor = room.monitor
        entries = room.entries
        assignee = room.assignee
        closer = room.closer
        escalatesAt = room.escalatesAt
        lastStage = room.lastStage
        subscribers = room.subscribers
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
        if let assignee { return "\(assignee) has this incident." }
        guard let escalatesAt else { return "Nobody has taken this incident yet." }
        // Overdue only until the job runs, which takes a moment.
        let when = escalatesAt > .now ? "at \(escalatesAt.formatted(date: .omitted, time: .shortened))" : "any moment now"
        return "Nobody has taken this incident yet. Vigie alerts the admins \(when) if nobody does."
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

    var postmortemPath: String {
        "/incidents/\(incident.id)/postmortem"
    }

    var markdownPath: String {
        "/incidents/\(incident.id)/postmortem.md"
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
        if entry.kind == .escalated { return "entry vigie escalated" }
        if entry.kind == .published { return "entry action published" }
        return entry.byVigie ? "entry vigie" : entry.kind == .note ? "entry note" : "entry action"
    }

    static let stageOptions = StatusUpdate.Stage.allCases.map { (value: $0.rawValue, label: $0.name) }

    /// Resolved once the monitor answers again, or the stage of the last update.
    var defaultStage: StatusUpdate.Stage {
        incident.isRecovered ? .resolved : lastStage ?? .investigating
    }

    var publicValues: FormValues {
        publicForm ?? FormValues(["stage": defaultStage.rawValue])
    }

    var statusPath: String {
        "/status/\(monitor.organizationId)"
    }

    /// Who reads a public update.
    var publicReach: String {
        let mail = switch subscribers {
        case 0: "nobody subscribed to it yet"
        case 1: "1 subscriber gets it by email"
        default: "\(subscribers) subscribers get it by email"
        }
        return "Anyone can read it on your status page, and \(mail)."
    }

    func text(_ entry: IncidentEntry) -> String {
        entry.sentence(for: monitor)
    }
}
