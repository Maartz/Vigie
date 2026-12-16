import Roost

/// What the reader narrowed the audit log to, all of it in the URL: `?q=` searches who,
/// what and the details, `?who=` keeps one person's changes (`vigie` for Vigie's own),
/// `?what=` one kind of change, `?from=` and `?to=` days in UTC, both included, and
/// `?order=oldest` turns the log around. The CSV export takes the same filter.
struct AuditFilter: Sendable, Equatable {
    enum Topic: String, Sendable, CaseIterable {
        case members, monitors, maintenance, tokens, organization

        var label: String {
            switch self {
            // Members also covers invitations, and Organization the log's exports.
            case .members: "Members"
            case .monitors: "Monitors"
            case .maintenance: "Maintenance"
            case .tokens: "API tokens"
            case .organization: "Organization"
            }
        }

        /// The actions it covers start with one of these.
        var prefixes: [String] {
            switch self {
            case .members: ["member.", "invitation."]
            case .monitors: ["monitor."]
            case .maintenance: ["maintenance."]
            case .tokens: ["api_token."]
            case .organization: ["organization.", "on_call.", "audit."]
            }
        }
    }

    /// `who` for the changes Vigie made itself.
    static let vigie = "vigie"
    static let searchLimit = 100

    var search = ""
    /// A user's id, or `vigie`.
    var who: String?
    var what: Topic?
    /// The first day, at midnight UTC.
    var from: Date?
    /// The last day, at midnight UTC: its events count.
    var to: Date?
    var oldestFirst = false

    init(search: String = "", who: String? = nil, what: Topic? = nil, from: Date? = nil, to: Date? = nil, oldestFirst: Bool = false) {
        self.search = String(search.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.searchLimit))
        self.who = who.flatMap { $0 == Self.vigie || UUID(uuidString: $0) != nil ? $0 : nil }
        self.what = what
        self.from = from
        self.to = to
        self.oldestFirst = oldestFirst
    }

    /// From a URL's query or a form's fields. What it can't read, such as a day written
    /// another way, it leaves out.
    init(_ value: (String) -> String?) {
        self.init(
            search: value("q") ?? "", who: value("who"), what: value("what").flatMap(Topic.init(rawValue:)),
            from: value("from").flatMap(UTC.day), to: value("to").flatMap(UTC.day), oldestFirst: value("order") == "oldest"
        )
    }

    init(_ location: LiveLocation) {
        self.init { location.value($0) }
    }

    var isRefined: Bool {
        self != AuditFilter()
    }

    /// Fewer events than the whole log can match.
    var narrows: Bool {
        !search.isEmpty || who != nil || what != nil || from != nil || to != nil
    }

    private var items: [(String, String)] {
        var items: [(String, String)] = []
        if !search.isEmpty { items.append(("q", search)) }
        if let who { items.append(("who", who)) }
        if let what { items.append(("what", what.rawValue)) }
        if let from { items.append(("from", UTC.day(from))) }
        if let to { items.append(("to", UTC.day(to))) }
        if oldestFirst { items.append(("order", "oldest")) }
        return items
    }

    /// The log's URL with this filter at `page`.
    func path(page: Int = 1) -> String {
        URLQuery.path("/organization/audit", items + (page > 1 ? [("page", String(page))] : []))
    }

    /// The CSV of what the log shows, every page of it: without days, from `start`, the
    /// organization's first, through `today`.
    func exportPath(start: Date, today: Date) -> String {
        var filter = self
        filter.from = from ?? UTC.calendar.startOfDay(for: start)
        filter.to = to ?? UTC.calendar.startOfDay(for: today)
        filter.oldestFirst = false
        return URLQuery.path("/organization/audit/export.csv", filter.items)
    }

    /// The events it keeps, newest or oldest first.
    func apply(_ query: Query<AuditEvent>) -> Query<AuditEvent> {
        narrow(query).orderBy(\.id, oldestFirst ? .asc : .desc)
    }

    /// The events it keeps, in no order.
    func narrow(_ query: Query<AuditEvent>) -> Query<AuditEvent> {
        var query = query
        if !search.isEmpty {
            let search = search
            // "invited" also finds what the log calls "Invited a member".
            let named = AuditLog.actionNames.filter { $0.value.localizedCaseInsensitiveContains(search) }.map(\.key)
            query = query.where {
                $0.actorEmail.iContains(search) || $0.action.iContains(search) || $0.details.iContains(search) || $0.action.in(named)
            }
        }
        if who == Self.vigie {
            query = query.where { $0.actorId.isNull() }
        } else if let id = who.flatMap(UUID.init(uuidString:)) {
            query = query.where { $0.actorId == id }
        }
        if let what {
            query = query.where { event in
                what.prefixes.dropFirst().reduce(event.action.startsWith(what.prefixes[0])) { $0 || event.action.startsWith($1) }
            }
        }
        if let from {
            query = query.where { $0.createdAt >= from }
        }
        if let to, let end = UTC.calendar.date(byAdding: .day, value: 1, to: to) {
            query = query.where { $0.createdAt < end }
        }
        return query
    }
}
