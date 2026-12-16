import Roost

struct MonitorsLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let organizationId: UUID
        /// The monitors by state, down first.
        var board = MonitorBoard()
        /// The incidents still down: who has each one, for the list's "Who has it".
        var rail = NowRail()
        var canManage = false
        /// For admins: nobody receives the organization's alerts.
        var noResponder = false
        var accessRemoved = false
        /// What the URL opens over the list: `?new`, `?peek=<id>`, `?edit=<id>` or `?archive=<id>`.
        var modal: MonitorModal?
        var connected = false
        var latency: LatencyLoad = .success(.empty)
        /// How many monitors are archived, for the link to their page.
        var archivedCount = 0
        /// The search, state, kind and order the reader chose, in the URL.
        var filter = MonitorFilter()
        /// The page of up monitors, `?page=` in its URL. A URL without it keeps the page, so
        /// that opening and closing a modal stays where the reader was.
        var upPage = 1
        /// While something is down, the up monitors fold unless the reader asked for them
        /// all, with `?up=all`; `?up=few` folds them again.
        var showAllUp = false
        /// Who is on call now; nil without a rotation.
        var onCall: OnCallHeadline?
    }

    func topics(_ conn: Connection, context _: LiveContext) throws -> [String] {
        guard let organizationId = conn.currentOrganizationID else {
            throw NexusHTTPError(.forbidden, message: "You're not a member of any organization")
        }
        return [MonitorEvent.topic(organizationId)]
    }

    func mount(_ conn: Connection, context: LiveContext) async throws -> State {
        let member = try await Member.current(conn)
        let state = State(organizationId: member.organizationId, connected: context.isConnected)
        return try await Self.refresh(state, as: member, conn)
    }

    /// Runs after `mount`, then each time the URL changes without loading a page: an
    /// `esw-patch` link, the back button, or a handler's `LiveNavigation.patch`.
    /// A URL that opens nothing, such as an unknown id, shows the list alone.
    func handleParams(_ location: LiveLocation, state: State, conn: Connection) async throws -> State {
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            return State(organizationId: state.organizationId, accessRemoved: true)
        }
        let context = MonitorsContext(member: member, repo: conn.repo())
        let canManage = member.can(.manageMonitors)
        var next = state
        let filter = state.filter.updated(from: location)
        // Another search starts at the first page.
        let page = location.value("page").flatMap(Int.init) ?? (filter == state.filter ? state.upPage : 1)
        // A page of up monitors past the first shows them all.
        let showAllUp = location.value("up").map { $0 == "all" } ?? (page > 1 || state.showAllUp)
        if page != state.upPage || showAllUp != state.showAllUp || filter != state.filter {
            next.upPage = page
            next.showAllUp = showAllUp
            next.filter = filter
            next = try await Self.refresh(next, as: member, conn)
        }
        next.modal = nil
        // A concrete value cancels a pending read when closing or replacing the card.
        next.latency = .success(.empty)
        if let id = location.value("peek", as: UUID.self) {
            if let page = try? await MonitorShowView.load(id, context) {
                next.modal = .peek(page)
                next.latency = state.connected ? await loadLatency(\.latency, for: page.monitor, on: conn) : .loading
            }
        } else if canManage, let id = location.value("edit", as: UUID.self),
                  let monitor = try? await context.get(id), !monitor.isArchived
        {
            next.modal = .edit(monitor, FormValues(monitor, Monitor.editable))
        } else if canManage, let id = location.value("archive", as: UUID.self),
                  let monitor = try? await context.get(id), !monitor.isArchived
        {
            next.modal = .archive(monitor, FormValues([:]))
        } else if canManage, location.query["new"] != nil {
            next.modal = .new(FormValues([:]))
        }
        return next
    }

    func handleInfo(_ event: MonitorEvent, state: State, conn: Connection) async throws -> State {
        // A check that leaves every status as it was, on a monitor this page doesn't show:
        // nothing to read again. With many monitors, most checks are such.
        if !event.statusChanged, let id = event.monitor, !Self.shows(id, state) {
            return state
        }
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            return State(organizationId: state.organizationId, accessRemoved: true)
        }
        var next = try await Self.refresh(state, as: member, conn)
        // The open card follows its monitor's checks; it closes if the monitor is gone.
        if case let .peek(page)? = state.modal, event.monitor == nil || event.monitor == page.monitor.id {
            let context = MonitorsContext(member: member, repo: conn.repo())
            let updated = try? await MonitorShowView.load(page.monitor.id, context)
            next.modal = updated.map(MonitorModal.peek)
            next.latency = await loadLatency(\.latency, for: updated?.monitor, on: conn)
        }
        return next
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            return State(organizationId: state.organizationId, accessRemoved: true)
        }
        let context = MonitorsContext(member: member, repo: conn.repo())
        var next = state
        next.canManage = member.can(.manageMonitors)
        switch event.name {
        case "validate", "save":
            guard let modal = state.modal else { throw LiveError.invalidEvent }
            let values = event.values.compactMapValues(\.first)
            do {
                let changes = try FormValues(values).decode(Monitor.editable)
                if event.name == "save" {
                    let saved = switch modal {
                    case .new: try await context.create(changes)
                    case let .edit(monitor, _): try await context.update(monitor.id, with: changes)
                    case .peek, .archive: throw LiveError.invalidEvent
                    }
                    next = try await Self.refresh(next, as: member, conn)
                    try LiveNavigation.patch(to: "/monitors?peek=\(saved.id)")
                } else {
                    _ = try await Monitor.validate(changes)
                    next.modal = modal.with(FormValues(values))
                }
            } catch let errors as ValidationErrors {
                next.modal = modal.with(FormValues(values, errors: errors))
            }
        case "archive":
            guard case let .archive(monitor, _)? = state.modal else { throw LiveError.invalidEvent }
            let values = event.values.compactMapValues(\.first)
            do {
                try await context.archive(monitor.id, reason: values["reason"] ?? "")
                next = try await Self.refresh(next, as: member, conn)
                try LiveNavigation.patch(to: Self.listPath(next))
            } catch let errors as ValidationErrors {
                next.modal = state.modal?.with(FormValues(values, errors: errors))
            }
        case "filter":
            // The toolbar, as the reader types: the URL follows, without a history entry
            // per keystroke.
            let values = event.values.compactMapValues(\.first)
            next.filter = MonitorFilter(
                search: values["q"] ?? "", state: state.filter.state, kind: values["kind"],
                sort: values["sort"].flatMap(MonitorFilter.Sort.init(rawValue:)) ?? .urgency
            )
            try await refilter(&next, from: state, as: member, conn)
        case "state":
            // The tally: show only this state, or all of them again.
            next.filter = state.filter.toggling(event.values["state"]?.first ?? "")
            try await refilter(&next, from: state, as: member, conn)
        case "clear-filters":
            next.filter = MonitorFilter()
            try await refilter(&next, from: state, as: member, conn)
        case "close-modal":
            try LiveNavigation.patch(to: Self.listPath(state))
        default:
            throw LiveError.invalidEvent
        }
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        if state.accessRemoved {
            return AccessRemovedView().render()
        }
        var modal = state.modal
        if case .peek(var page)? = modal {
            page.latencyHistory = state.latency
            modal = .peek(page)
        }
        return MonitorsLiveView(
            board: state.board, rail: state.rail, organizationId: state.organizationId, canManage: state.canManage,
            noResponder: state.noResponder, modal: modal, archivedCount: state.archivedCount, filter: state.filter,
            onCall: state.onCall
        ).render()
    }

    /// Reads the list again for a new filter, from its first page, and puts the filter in
    /// the URL. A changed filter replaces the URL: back leaves the list.
    private func refilter(_ next: inout State, from state: State, as member: Member, _ conn: Connection) async throws {
        guard next.filter != state.filter else { return }
        next.upPage = 1
        next = try await Self.refresh(next, as: member, conn)
        try LiveNavigation.patch(to: Self.listPath(next), replace: true)
    }

    /// Whether the page shows the monitor: in its rows or its open card.
    static func shows(_ id: UUID, _ state: State) -> Bool {
        if case let .peek(page)? = state.modal, page.monitor.id == id { return true }
        return state.board.rows.contains { $0.monitor.id == id }
    }

    /// The list at the reader's page.
    static func listPath(_ state: State) -> String {
        MonitorsLiveView.listPath(state.board, filter: state.filter)
    }

    /// Reads the page again: its monitors with their last hour, and the header's counts.
    private static func refresh(_ state: State, as member: Member, _ conn: Connection) async throws -> State {
        var next = state
        next.canManage = member.can(.manageMonitors)
        let context = MonitorsContext(member: member, repo: conn.repo())
        let since = Date.now.addingTimeInterval(-3600)
        next.board = try await context.board(matching: state.filter, upPage: state.upPage, foldUp: !state.showAllUp, since: since)
        next.rail = try await NowRail.load(for: member, repo: conn.repo())
        if state.filter.sort == .urgency {
            // As the rail orders them: nobody's first, the nearest escalation first.
            let order = Dictionary(next.rail.tickets.enumerated().map { ($1.monitor.id, $0) }, uniquingKeysWith: min)
            next.board.down = next.board.down.enumerated()
                .sorted { (order[$0.element.monitor.id] ?? .max, $0.offset) < (order[$1.element.monitor.id] ?? .max, $1.offset) }
                .map(\.element)
        }
        next.archivedCount = try await context.archivedCount()
        next.onCall = try await OnCallContext(member: member, repo: conn.repo()).headline()
        next.noResponder = false
        if member.can(.manageMembers) {
            next.noResponder = try await !OrganizationsContext(member: member, repo: conn.repo()).hasActiveResponder()
        }
        return next
    }
}
