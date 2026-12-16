import Roost

/// What the list opens over itself, from its URL: `?new`, `?peek=<id>`, `?edit=<id>` or
/// `?archive=<id>`.
enum MonitorModal: Sendable {
    case new(FormValues)
    case peek(MonitorShowView)
    case edit(Monitor, FormValues)
    case archive(Monitor, FormValues)

    /// The same modal, with its form as the reader is filling it in.
    func with(_ form: FormValues) -> MonitorModal {
        switch self {
        case .new: .new(form)
        case let .edit(monitor, _): .edit(monitor, form)
        case let .archive(monitor, _): .archive(monitor, form)
        case .peek: self
        }
    }
}

@ESWTemplate("index.live.hesw")
struct MonitorsLiveView {
    /// The monitors by state, down first.
    let board: MonitorBoard
    /// The incidents still down, for "Who has it".
    var rail = NowRail()
    let organizationId: UUID
    /// Admins and responders change monitors; observers only read.
    var canManage = false
    /// For admins: nobody receives the organization's alerts.
    var noResponder = false
    var modal: MonitorModal? = nil
    /// How many monitors are archived: their page is linked under the list.
    var archivedCount = 0
    /// The search, state, kind and order the reader chose.
    var filter = MonitorFilter()
    /// Who is on call now; nil without a rotation.
    var onCall: OnCallHeadline? = nil

    /// The fleet map shows this many monitors at most.
    static let mapSize = 290

    /// Where closing a modal goes: the list at its page.
    var listPath: String {
        Self.listPath(board, filter: filter)
    }

    static func listPath(_ board: MonitorBoard, filter: MonitorFilter = MonitorFilter()) -> String {
        filter.path(page: board.folded ? 1 : board.upPagination.number)
    }

    /// The pager's links keep the filter.
    var pagerPath: String {
        filter.path()
    }

    var newForm: FormValues? {
        guard case let .new(form)? = modal else { return nil }
        return form
    }

    /// The card being looked at, as a list of zero or one, for the template's `:for`.
    var peeked: [MonitorShowView] {
        guard case let .peek(page)? = modal else { return [] }
        return [page]
    }

    var editing: Monitor? {
        guard case let .edit(monitor, _)? = modal else { return nil }
        return monitor
    }

    var editForm: FormValues {
        guard case let .edit(_, form)? = modal else { return FormValues([:]) }
        return form
    }

    /// The archive form, as a list of zero or one, for the template's `:for`.
    var archiving: [FormValues] {
        guard case let .archive(_, form)? = modal else { return [] }
        return [form]
    }

    var modalTitle: String {
        switch modal {
        case .new?: "New monitor"
        case let .peek(page)?: page.monitor.name
        case let .edit(monitor, _)?: "Edit \(monitor.name)"
        case let .archive(monitor, _)?: "Archive \(monitor.name)?"
        case nil: ""
        }
    }

    /// The full page each modal opens.
    var modalExpand: String {
        switch modal {
        case let .peek(page)?: "/monitors/\(page.monitor.id)"
        case let .edit(monitor, _)?: "/monitors/\(monitor.id)/edit"
        case let .archive(monitor, _)?: "/monitors/\(monitor.id)?archive"
        default: "/monitors/new"
        }
    }

    var archivedLink: String {
        archivedCount == 1 ? "1 archived monitor" : "\(archivedCount) archived monitors"
    }

    var subtitle: String {
        if filter.narrows {
            return "\(board.total) of \(board.fleetTotal) " + (board.fleetTotal == 1 ? "monitor" : "monitors")
        }
        return switch board.total {
        case 0: "Nothing watched yet"
        case 1: "1 monitor"
        default: "\(board.total) monitors"
        }
    }

    // MARK: The toolbar

    static let kindOptions = [(value: "", label: "All kinds"), (value: "http", label: "HTTP"), (value: "heartbeat", label: "Heartbeat")]
    static let sortOptions = MonitorFilter.Sort.allCases.map { (value: $0.rawValue, label: $0.label) }

    /// The toolbar's fields as the filter has them.
    var filterForm: FormValues {
        FormValues(["q": filter.search, "kind": filter.kind ?? "", "sort": filter.sort.rawValue])
    }

    /// Whether the tally's `state` is the one shown alone, for its aria-pressed.
    func pressed(_ state: String) -> String {
        filter.state == state ? "true" : "false"
    }

    func tallyClass(_ state: String) -> String {
        filter.state == state ? "\(state) is-on" : state
    }

    /// Nothing matches the search or the kind, though monitors exist.
    var noMatch: Bool {
        board.total == 0 && board.fleetTotal > 0
    }

    var noMatchText: String {
        filter.search.isEmpty ? "No monitor of this kind" : "No monitor matches “\(filter.search)”"
    }

    /// The groups the list shows: all of them, or the state the tally picked.
    func shows(_ state: String) -> Bool {
        filter.state == nil || filter.state == state
    }

    /// The tally picked a state that has no monitor right now.
    var stateIsEmpty: Bool {
        switch filter.state {
        case "down"?: board.down.isEmpty
        case "maintenance"?: board.maintenance.isEmpty
        case "pending"?: board.pending.isEmpty
        case "up"?: board.upCount == 0
        default: false
        }
    }

    var stateEmptyText: String {
        let scope = filter.narrows ? " that matches" : ""
        return switch filter.state {
        case "down"?: "No monitor\(scope) is down."
        case "maintenance"?: "No monitor\(scope) is in maintenance."
        case "pending"?: "Every monitor\(scope) has been checked."
        default: "No monitor\(scope) is up."
        }
    }

    // MARK: The tally

    var unowned: Int {
        rail.unowned
    }

    /// Under the down count: how many are not taken yet, or that all are.
    var downNote: String {
        board.down.isEmpty ? "Nothing open" : "All taken"
    }

    /// When the last maintenance window going on ends.
    var lastMaintenanceEnd: Date? {
        board.maintenanceEnds.values.max()
    }

    var upNote: String {
        guard board.upCount > 0 else { return "None right now" }
        return board.medianLatency.map { "Median \($0) ms" } ?? "Answering"
    }

    /// One mark per monitor, worst first, up to `mapSize`.
    var fleet: [FleetMark] {
        let marks = [(board.down.count, "d"), (board.maintenance.count, "m"), (board.pending.count, "p"), (board.upCount, "")]
            .flatMap { count, kind in Array(repeating: kind, count: count) }
        return marks.prefix(Self.mapSize).enumerated().map { FleetMark(id: $0.offset, kind: $0.element) }
    }

    var fleetCaption: String {
        let which = filter.narrows ? "matching " : ""
        if board.total == 1 { return "The only \(which)monitor" }
        return board.total > Self.mapSize
            ? "The first \(Self.mapSize) of \(board.total) \(which)monitors, worst first"
            : "All \(board.total) \(which)monitors, worst first"
    }

    var fleetLabel: String {
        [
            board.down.isEmpty ? nil : "\(board.down.count) down",
            board.maintenance.isEmpty ? nil : "\(board.maintenance.count) in maintenance",
            board.pending.isEmpty ? nil : "\(board.pending.count) not checked yet",
            "\(board.upCount) up",
        ].compactMap(\.self).joined(separator: ", ")
    }

    // MARK: The groups

    /// How many up monitors the fold hides.
    var hiddenUp: Int {
        board.upCount - board.up.count
    }

    var upNoteInGroup: String {
        if board.folded { return "Those that failed last" }
        let order = filter.sort == .urgency ? MonitorFilter.Sort.name.label : filter.sort.label
        return board.upPagination.pages > 1 ? "\(order), \(board.upPagination.range)" : order
    }

    /// Up monitors all shown while something is down: they can fold again.
    var canFold: Bool {
        !board.folded && !filter.isRefined && !board.down.isEmpty && board.upCount > MonitorsContext.foldedUp
    }

    func row(_ item: MonitorHistory) -> MonitorRow.Model {
        MonitorRow.Model(
            item: item, ticket: rail.tickets.first { $0.monitor.id == item.monitor.id },
            why: why(item), maintenanceEnd: board.maintenanceEnds[item.monitor.id], reader: rail.reader
        )
    }

    /// The line under a monitor's name: why it's down and for how long, until when its
    /// maintenance runs, or that it waits for its first check.
    func why(_ item: MonitorHistory) -> String {
        switch item.monitor.lastStatus {
        case "down": reason(item)
        case Check.maintenance?: "In maintenance"
        case nil: "Waiting for its first check"
        default: ""
        }
    }

    func failure(_ item: MonitorHistory) -> String? {
        item.monitor.lastStatus == "down" ? item.monitor.lastFailure : nil
    }

    /// Why it's down and for how long, such as "HTTP 503 · for 12 min". A heartbeat's
    /// reason, "No ping for 1 h 12 min", already says how long.
    func reason(_ item: MonitorHistory) -> String {
        let since = item.monitor.isHeartbeat ? nil : item.downSince.map { "for " + $0.elapsed }
        let parts = [failure(item), since].compactMap(\.self)
        return parts.isEmpty ? "Down" : parts.joined(separator: " · ")
    }

    func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    func utc(_ date: Date) -> String {
        UTC.clock(date)
    }

}

/// One monitor on the fleet map: d down, m in maintenance, p not checked yet, or up.
struct FleetMark: Sendable {
    let id: Int
    let kind: String
}
