import Roost

struct MonitorLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let organizationId: UUID
        let monitorId: UUID
        /// `nil` once the reader's membership has ended while the page was open.
        var page: MonitorShowView?
        /// The archive modal's form, while `?archive` opens it.
        var archiveForm: FormValues?
    }

    func title(_ state: State) -> String? {
        state.page?.monitor.name ?? "Access removed"
    }

    /// The monitor's own topic: the page follows the monitor's organization, which may not be
    /// the one the reader works in, and `topics` can't look it up.
    func topics(_: Connection, context: LiveContext) throws -> [String] {
        try [MonitorEvent.topic(monitor: Self.monitorId(context))]
    }

    func mount(_ conn: Connection, context: LiveContext) async throws -> State {
        let id = try Self.monitorId(context)
        let monitors = try await MonitorsContext(conn, monitor: id)
        return try await State(organizationId: monitors.organizationId, monitorId: id, page: MonitorShowView.load(id, monitors))
    }

    /// `?archive` opens the archive modal for those who can archive the monitor.
    func handleParams(_ location: LiveLocation, state: State, conn _: Connection) async throws -> State {
        var next = state
        next.archiveForm = location.query["archive"] != nil && state.page?.controls == true ? FormValues([:]) : nil
        return next
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        let path = "/monitors/\(state.monitorId)"
        switch event.name {
        case "archive":
            guard state.archiveForm != nil, let member = try await Member.of(conn, in: state.organizationId) else {
                throw LiveError.invalidEvent
            }
            let values = event.values.compactMapValues(\.first)
            let monitors = MonitorsContext(member: member, repo: conn.repo())
            do {
                try await monitors.archive(state.monitorId, reason: values["reason"] ?? "")
            } catch let errors as ValidationErrors {
                next.archiveForm = FormValues(values, errors: errors)
                return next
            }
            next.page = try await MonitorShowView.load(state.monitorId, monitors)
            try LiveNavigation.patch(to: path)
        case "close-modal":
            try LiveNavigation.patch(to: path)
        default:
            throw LiveError.invalidEvent
        }
        return next
    }

    func handleInfo(_: MonitorEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            next.page = nil
            return next
        }
        next.page = try await MonitorShowView.load(state.monitorId, MonitorsContext(member: member, repo: conn.repo()))
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        guard var page = state.page else { return AccessRemovedView().render() }
        page.archiveForm = state.archiveForm
        return page.render()
    }

    private static func monitorId(_ context: LiveContext) throws -> UUID {
        guard let id = context.parameters["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No monitor here")
        }
        return id
    }
}
