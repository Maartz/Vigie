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

    /// Why it's down, as the monitor page says it; nothing once it answers again.
    var failure: String? {
        incident.isRecovered ? nil : monitor.lastFailure
    }

    /// The start, in UTC until the browser shows it in the reader's zone.
    var startedText: String {
        UTC.minute(incident.startedAt) + " UTC"
    }

    var startedISO: String {
        incident.startedAt.ISO8601Format()
    }

    /// For the `Elapsed` hook, which counts on between two renders.
    var startedMs: String {
        String(Int(incident.startedAt.timeIntervalSince1970 * 1000))
    }

    var downFor: String {
        "for " + incident.startedAt.elapsed(until: incident.endedAt ?? .now)
    }

    var assigneeShort: String {
        isMine ? "You" : assignee ?? "Nobody yet"
    }

    var assigneeClass: String {
        assignee == nil && !isMine && !incident.isClosed ? "soon" : ""
    }

    /// When the admins hear of an incident nobody took.
    var escalationNote: String? {
        guard assignee == nil, !incident.isClosed, let escalatesAt else { return nil }
        // Overdue only until the job runs, which takes a moment.
        let when = escalatesAt > .now ? "at \(escalatesAt.formatted(date: .omitted, time: .shortened))" : "any moment now"
        return "Vigie alerts the admins \(when) if nobody takes it."
    }

    /// What customers read on the status page.
    var publishedStage: String {
        lastStage?.name ?? "Nothing published"
    }

    var takeLabel: String {
        assignee.map { "Take over from \($0)" } ?? "Take the incident"
    }

    /// Taking an incident nobody has is the next step; taking over is a choice.
    var takeButtonClass: String {
        assignee == nil ? "btn primary" : "btn"
    }

    var closeLabel: String {
        incident.isRecovered ? "Close incident" : "Close without recovery"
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

    /// In UTC until the browser shows it in the reader's zone.
    func time(_ entry: IncidentEntry) -> String {
        UTC.clock(entry.createdAt) + " UTC"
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

    /// A feed entry; a run of alert deliveries is one entry, so people's actions stand out.
    struct FeedItem: Sendable {
        let entry: IncidentEntry
        var deliveries: [IncidentEntry] = []

        var id: Int {
            entry.id
        }
    }

    var feed: [FeedItem] {
        entries.reduce(into: []) { items, entry in
            if entry.kind == .alertDelivered, items.last?.entry.kind == .alertDelivered {
                items[items.count - 1].deliveries.append(entry)
            } else {
                items.append(FeedItem(entry: entry, deliveries: entry.kind == .alertDelivered ? [entry] : []))
            }
        }
    }

    func deliverySummary(_ item: FeedItem) -> String {
        "\(item.deliveries.count) alerts delivered"
    }

    func isNote(_ entry: IncidentEntry) -> Bool {
        entry.kind == .note
    }
}
