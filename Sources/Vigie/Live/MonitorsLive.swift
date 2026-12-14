import Roost

struct MonitorsLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let organizationId: UUID
        var monitors: [MonitorHistory] = []
        var canManage = false
        /// For admins: nobody receives the organization's alerts.
        var noResponder = false
        var accessRemoved = false
        /// What the URL opens over the list: `?new`, `?peek=<id>`, `?edit=<id>` or `?archive=<id>`.
        var modal: MonitorModal?
        var archived: [Monitor] = []
        /// The list's page, `?page=` in its URL. A URL without it keeps the page, so that
        /// opening and closing a modal stays where the reader was.
        var pagination = Pagination(size: MonitorsContext.pageSize)
        var summary = MonitorSummary()
    }

    func topics(_ conn: Connection, context _: LiveContext) throws -> [String] {
        guard let organizationId = conn.currentOrganizationID else {
            throw NexusHTTPError(.forbidden, message: "You're not a member of any organization")
        }
        return [MonitorEvent.topic(organizationId)]
    }

    func mount(_ conn: Connection, context _: LiveContext) async throws -> State {
        let member = try await Member.current(conn)
        return try await Self.refresh(State(organizationId: member.organizationId), as: member, conn)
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
        if let page = location.value("page").flatMap(Int.init), page != state.pagination.number {
            next.pagination.number = page
            next = try await Self.refresh(next, as: member, conn)
        }
        next.modal = nil
        if let id = location.value("peek").flatMap(UUID.init(uuidString:)) {
            next.modal = try? await .peek(MonitorShowView.load(id, context))
        } else if canManage, let id = location.value("edit").flatMap(UUID.init(uuidString:)),
                  let monitor = try? await context.get(id), !monitor.isArchived
        {
            next.modal = .edit(monitor, FormValues(monitor, Monitor.editable))
        } else if canManage, let id = location.value("archive").flatMap(UUID.init(uuidString:)),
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
        if case let .peek(page)? = state.modal {
            next.modal = try? await .peek(MonitorShowView.load(page.monitor.id, MonitorsContext(member: member, repo: conn.repo())))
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
        return MonitorsLiveView(
            monitors: state.monitors, organizationId: state.organizationId, canManage: state.canManage,
            noResponder: state.noResponder, modal: state.modal, archived: state.archived,
            pagination: state.pagination, summary: state.summary
        ).render()
    }

    /// Whether the page shows the monitor: in its rows, its banners or its open card.
    static func shows(_ id: UUID, _ state: State) -> Bool {
        if case let .peek(page)? = state.modal, page.monitor.id == id { return true }
        return state.monitors.contains { $0.monitor.id == id } || state.summary.down.contains { $0.monitor.id == id }
    }

    /// The list at the reader's page.
    static func listPath(_ state: State) -> String {
        state.pagination.number > 1 ? "/monitors?page=\(state.pagination.number)" : "/monitors"
    }

    /// Reads the page again: its monitors with their last hour, and the header's counts.
    private static func refresh(_ state: State, as member: Member, _ conn: Connection) async throws -> State {
        var next = state
        next.canManage = member.can(.manageMonitors)
        let context = MonitorsContext(member: member, repo: conn.repo())
        let since = Date.now.addingTimeInterval(-3600)
        (next.monitors, next.pagination) = try await context.page(state.pagination.number, since: since)
        next.summary = try await context.summary(since: since)
        next.archived = try await context.archived()
        next.noResponder = false
        if member.can(.manageMembers) {
            next.noResponder = try await !MembersContext(member: member, repo: conn.repo()).hasActiveResponder()
        }
        return next
    }
}
