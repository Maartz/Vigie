import Roost

@ESWTemplate("incident.live.hesw")
struct IncidentView {
    let incident: Incident
    let monitor: Monitor
    let entries: [IncidentEntry]
    let assignee: Person?
    let closer: String?
    let escalatesAt: Date?
    let lastStage: StatusUpdate.Stage?
    let subscribers: Int
    let teammates: [Teammate]
    /// Whom Vigie paged about it first, by name.
    let paged: String?
    /// Whom escalation alerts: "every responder and admin" with a rotation, else "the admins".
    let escalatesTo: String
    /// The reader.
    let me: Member
    var closeForm: FormValues? = nil
    /// The hand-over's form, open in its modal.
    var handoverForm: FormValues? = nil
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
        teammates = room.teammates
        paged = room.paged
        escalatesTo = room.rotation ? "every responder and admin" : "the admins"
        self.me = me
    }

    /// An admin or a responder, in an incident that isn't closed.
    var canAct: Bool {
        me.can(.actOnIncident) && !incident.isClosed
    }

    var isMine: Bool {
        incident.assigneeId == me.user.id
    }

    var stateName: String {
        incident.isClosed ? "Closed" : incident.isRecovered ? "Recovered, not closed" : "Ongoing incident"
    }

    var badgeClass: String {
        incident.isClosed ? "badge" : incident.isRecovered ? "badge up" : "badge down"
    }

    var badgeGlyph: String {
        incident.isClosed ? "g sm closed" : incident.isRecovered ? "g sm up" : "g sm down"
    }

    // MARK: The console's clock

    /// Still down, and not closed: the clock runs.
    var isLive: Bool {
        !incident.isRecovered && !incident.isClosed
    }

    var clockLabel: String {
        isLive ? "Down for" : "Was down for"
    }

    /// When the clock stopped: the recovery, or the closing of an incident that never
    /// recovered.
    var clockEnd: Date {
        incident.endedAt ?? incident.closedAt ?? .now
    }

    var clockText: String {
        incident.startedAt.stopwatch(until: clockEnd)
    }

    var clockClass: String {
        isLive ? "c-time" : incident.isRecovered ? "c-time recovered" : "c-time stopped"
    }

    var endedISO: String {
        clockEnd.ISO8601Format()
    }

    /// The time in the timeline's "now" row, which the browser keeps counting.
    var nowText: String {
        UTC.clock(.now) + " UTC"
    }

    /// The span's start: its zone goes after its end, when both are the same day.
    var spanStartText: String {
        sameDay ? UTC.minute(incident.startedAt) : startedText
    }

    private var sameDay: Bool {
        UTC.day(incident.startedAt) == UTC.day(clockEnd)
    }

    var endedText: String {
        (sameDay ? UTC.clock(clockEnd) : UTC.minute(clockEnd)) + " UTC"
    }

    // MARK: The console's facts

    var failureText: String {
        failure ?? "Down"
    }

    var lastChecked: Date? {
        monitor.lastCheckedAt
    }

    var recoveredText: String {
        monitor.isHeartbeat ? "Pinged again" : "Answers again"
    }

    /// The last public update, and who published it.
    var lastPublished: IncidentEntry? {
        entries.last { $0.kind == .published }
    }

    /// One mark per stage, lit up to the stage published last.
    var stepper: [StageStep] {
        Self.steps(upTo: lastStage)
    }

    static func steps(upTo stage: StatusUpdate.Stage?) -> [StageStep] {
        let reached = stage.flatMap { StatusUpdate.Stage.allCases.firstIndex(of: $0) } ?? -1
        return StatusUpdate.Stage.allCases.enumerated().map { StageStep(id: $1.rawValue, lit: $0 <= reached) }
    }

    // MARK: Who has it

    /// "Paged Rex Alvarez", or "Nobody yet" when Vigie paged nobody.
    var nobody: String {
        paged.map { "Paged \($0)" } ?? "Nobody yet"
    }

    var ownerName: String {
        isMine ? "You" : assignee?.displayName ?? "Nobody yet"
    }

    /// An email is long: it gets a smaller size than a name.
    var ownerClass: String {
        isMine || assignee?.name != nil ? "who-big" : "who-big email"
    }

    var hasOwner: Bool {
        isMine || assignee != nil
    }

    var ownerInitials: String {
        (isMine ? me.user.person : assignee)?.initials ?? "?"
    }

    /// When its responder took it.
    var takenAt: Date? {
        hasOwner ? entries.last { $0.kind == .taken || $0.kind == .takenByText }?.createdAt : nil
    }

    /// Vigie alerted the admins, and nobody has taken it since.
    var escalated: Bool {
        !hasOwner && !incident.isClosed && entries.contains { $0.kind == .escalated }
    }

    var escalatedAt: Date? {
        entries.last { $0.kind == .escalated }?.createdAt
    }

    var fuseStyle: String {
        guard let escalatesAt else { return "" }
        let span = escalatesAt.timeIntervalSince(incident.startedAt)
        let burnt = span > 0 ? Date.now.timeIntervalSince(incident.startedAt) / span : 1
        return "--burnt: " + String(format: "%.3f", Swift.min(1, Swift.max(0, burnt)))
    }

    /// "12 min left", as the browser goes on counting it.
    var minutesLeft: String {
        guard let escalatesAt else { return "" }
        let minutes = Int((escalatesAt.timeIntervalSinceNow / 60).rounded(.up))
        return minutes > 0 ? "\(minutes) min left" : "Any moment"
    }

    var minutesUntil: String {
        guard let escalatesAt else { return "" }
        let minutes = Int((escalatesAt.timeIntervalSinceNow / 60).rounded(.up))
        return minutes > 0 ? "in \(minutes) min" : "any moment"
    }

    /// Take the incident nobody has: the one thing to do, kept in sight on a phone.
    var canTakeFirst: Bool {
        canAct && !hasOwner && !incident.isRecovered
    }

    func iso(_ date: Date?) -> String {
        date?.ISO8601Format() ?? ""
    }

    func utc(_ date: Date?) -> String {
        date.map { UTC.clock($0) } ?? ""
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

    /// For the browser's clocks, which count on between two renders.
    var startedMs: String {
        incident.startedAt.milliseconds
    }

    /// Overdue only until the job runs, which takes a moment.
    var escalationDue: Bool {
        (escalatesAt ?? .distantFuture) <= .now
    }

    /// What customers read on the status page.
    var publishedStage: String {
        lastStage?.name ?? "Nothing published"
    }

    var takeLabel: String {
        assignee.map { "Take over from \($0.displayName)" } ?? "Take the incident"
    }

    /// Taking an incident nobody has is the next step; taking over is a choice.
    var takeButtonClass: String {
        hasOwner ? "btn lg" : "btn take lg"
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

    // MARK: Handing over

    /// Who it can go to: the others who act, but not whoever has it.
    var handoverChoices: [(value: String, label: String)] {
        teammates.filter { $0.id != me.user.id && $0.id != incident.assigneeId }
            .map { (value: $0.id.uuidString, label: "\($0.name), \($0.role.rawValue)") }
    }

    /// The choices after a prompt: nobody is picked for the reader.
    var handoverOptions: [(value: String, label: String)] {
        [(value: "", label: "Choose a teammate")] + handoverChoices
    }

    var canHandOver: Bool {
        canAct && !handoverChoices.isEmpty
    }

    var handoverPath: String {
        "/incidents/\(incident.id)?handover"
    }

    var handoverValues: FormValues {
        handoverForm ?? FormValues([:])
    }

    var handoverRefusals: [String] {
        handoverValues.errors.modelErrors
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

    /// "Closed at 2026-12-13 21:30 UTC by rex@acme.test."
    var closedNote: String {
        "Closed at \(UTC.minute(incident.closedAt ?? .now)) UTC by \(closer ?? "Vigie")."
    }

    /// Nothing published: the status page still shows the monitor down, without a word.
    var silenceNote: String {
        isLive ? "Customers see it down, with no explanation" : "Nothing was posted publicly"
    }

    /// The monitor is on the status page: its incident can be told there.
    var isPublic: Bool {
        monitor.isPublic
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

    // MARK: The timeline

    /// The entry's place on the timeline: what its node shows, and how its text reads.
    func look(_ entry: IncidentEntry) -> EntryLook {
        switch entry.kind {
        case .opened, .downAgain: .opened
        case .recovered: .recovered
        case .alertDelivered: .delivery
        case .escalated: .escalated
        case .note: .note
        case .published: .published
        case .taken, .takenByText, .handedOver, .closed, .closedUnrecovered: entry.byVigie ? .vigie : .action
        }
    }

    func itemClass(_ item: FeedItem) -> String {
        "tl-item " + look(item.entry).rawValue
    }

    func nodeClass(_ entry: IncidentEntry) -> String {
        switch look(entry) {
        case .opened: "tl-node opened"
        case .recovered: "tl-node recovered"
        case .delivery, .escalated, .vigie: "tl-node sys"
        case .note, .published, .action: "tl-node"
        }
    }

    func isPerson(_ entry: IncidentEntry) -> Bool {
        !entry.byVigie
    }

    func nodeIcon(_ entry: IncidentEntry) -> String {
        switch look(entry) {
        case .delivery: "mail"
        case .escalated: "bell"
        default: "check"
        }
    }

    func hasIcon(_ entry: IncidentEntry) -> Bool {
        entry.byVigie && [.delivery, .escalated, .vigie].contains(look(entry))
    }

    func hasGlyph(_ entry: IncidentEntry) -> Bool {
        [.opened, .recovered].contains(look(entry))
    }

    func glyph(_ entry: IncidentEntry) -> String {
        look(entry) == .recovered ? "g up" : "g down"
    }

    func textClass(_ entry: IncidentEntry) -> String {
        switch look(entry) {
        case .opened, .recovered: "tl-text lead"
        case .action: "tl-text act"
        case .escalated: "tl-text warn"
        default: "tl-text"
        }
    }

    /// Plain text under its author; a note is a bubble, an update a card.
    func isPlain(_ item: FeedItem) -> Bool {
        item.deliveries.count < 2 && ![.note, .published].contains(look(item.entry))
    }

    /// A public update: its stage and its message, as the entry's body keeps them.
    func update(_ entry: IncidentEntry) -> (stage: StatusUpdate.Stage?, message: String) {
        let body = entry.body ?? ""
        for stage in StatusUpdate.Stage.allCases where body.hasPrefix(stage.name + ". ") {
            return (stage, String(body.dropFirst(stage.name.count + 2)))
        }
        return (nil, body)
    }

    func updateStage(_ entry: IncidentEntry) -> String {
        update(entry).stage?.name ?? "Update"
    }

    func updateSteps(_ entry: IncidentEntry) -> [StageStep] {
        Self.steps(upTo: update(entry).stage)
    }

    func updateMessage(_ entry: IncidentEntry) -> String {
        update(entry).message
    }

    /// The reach of a public update: who could read it.
    var updateReach: String {
        subscribers == 0 ? "Seen by customers" : "Seen by customers, mailed to subscribers"
    }

    static let stageOptions = StatusUpdate.Stage.allCases.map { (value: $0.rawValue, label: $0.name) }

    /// The stage the public form has chosen.
    var chosenStage: String {
        let value = publicValues["stage"].value
        return value.isEmpty ? defaultStage.rawValue : value
    }

    var stageErrors: [String] {
        publicValues["stage"].errors
    }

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

/// How an entry sits on the timeline.
enum EntryLook: String, Sendable {
    case opened, recovered, delivery, escalated, note, published, action, vigie
}

/// One mark of a stage stepper.
struct StageStep: Sendable {
    let id: String
    let lit: Bool
}
