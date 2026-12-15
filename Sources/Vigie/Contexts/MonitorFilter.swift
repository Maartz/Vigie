import Roost

/// What the reader narrowed the monitors list to, kept in its URL: `?q=` searches names
/// and addresses, `?status=` keeps one state, `?kind=` one kind of check, and `?sort=`
/// orders each group.
struct MonitorFilter: Sendable, Equatable {
    enum Sort: String, Sendable, CaseIterable {
        /// Down in the rail's order, nobody's first; the other groups by name.
        case urgency
        case name
        /// The slowest last answer first.
        case slowest
        /// The last added first.
        case newest

        var label: String {
            switch self {
            case .urgency: "Urgent first"
            case .name: "By name"
            case .slowest: "Slowest first"
            case .newest: "Newest first"
            }
        }
    }

    /// The states the tally filters on, in its order.
    static let states = ["down", "maintenance", "pending", "up"]
    static let searchLimit = 100

    var search = ""
    /// down, maintenance, pending or up.
    var state: String?
    /// http or heartbeat.
    var kind: String?
    var sort = Sort.urgency

    /// The reader searched, filtered or reordered: nothing folds then.
    var isRefined: Bool {
        !search.isEmpty || state != nil || kind != nil || sort != .urgency
    }

    /// Fewer monitors than the whole fleet can match.
    var narrows: Bool {
        !search.isEmpty || kind != nil
    }

    /// The toolbar's fields: `q`, `kind` and `sort`. The state comes from the tally.
    init(search: String = "", state: String? = nil, kind: String? = nil, sort: Sort = .urgency) {
        self.search = Self.clean(search)
        self.state = state.flatMap { Self.states.contains($0) ? $0 : nil }
        self.kind = kind.flatMap { Monitor.kind.contains($0) ? $0 : nil }
        self.sort = sort
    }

    /// The filter with the keys `location` carries; the others keep their value, so that
    /// opening and closing a modal, whose URLs carry none, leaves the list as it was.
    func updated(from location: LiveLocation) -> MonitorFilter {
        MonitorFilter(
            search: location.value("q") ?? search,
            state: location.query["status"] == nil ? state : location.value("status"),
            kind: location.query["kind"] == nil ? kind : location.value("kind"),
            sort: location.value("sort").map { Sort(rawValue: $0) ?? .urgency } ?? sort
        )
    }

    /// The same filter, showing only `state`, or every state again if it was the one shown.
    func toggling(_ state: String) -> MonitorFilter {
        var next = self
        next.state = self.state == state ? nil : (Self.states.contains(state) ? state : nil)
        return next
    }

    /// The list's URL with this filter at `page`. It names only what differs from the
    /// whole list, most urgent first.
    func path(page: Int = 1) -> String {
        var items: [(String, String)] = []
        if !search.isEmpty { items.append(("q", search)) }
        if let state { items.append(("status", state)) }
        if let kind { items.append(("kind", kind)) }
        if sort != .urgency { items.append(("sort", sort.rawValue)) }
        if page > 1 { items.append(("page", String(page))) }
        return URLQuery.path("/monitors", items)
    }

    private static func clean(_ search: String) -> String {
        String(search.trimmingCharacters(in: .whitespacesAndNewlines).prefix(searchLimit))
    }
}

/// Query strings that read back as they were written: every byte but the unreserved ones
/// is percent-encoded, "+" and "&" included.
enum URLQuery {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    /// `path` with `items` as its query, such as `/monitors?q=shop&page=2`.
    static func path(_ path: String, _ items: [(String, String)]) -> String {
        guard !items.isEmpty else { return path }
        return path + "?" + items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}
