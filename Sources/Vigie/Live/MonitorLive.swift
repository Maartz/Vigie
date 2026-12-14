import Roost

/// A monitor's page. Admins and responders archive it from `?archive`, and schedule a
/// maintenance window from `?maintenance`.
struct MonitorLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let organizationId: UUID
        let monitorId: UUID
        /// `nil` once the reader's membership has ended while the page was open.
        var page: MonitorShowView?
        /// The archive modal's form, while `?archive` opens it.
        var archiveForm: FormValues?
        /// The maintenance modal's form, while `?maintenance` opens it.
        var maintenanceForm: FormValues?
        var problem: String?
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

    /// `?archive` and `?maintenance` open their modal for those who manage the monitor.
    /// A window starts now and lasts an hour unless they change it.
    func handleParams(_ location: LiveLocation, state: State, conn _: Connection) async throws -> State {
        var next = state
        let controls = state.page?.controls == true
        next.archiveForm = location.query["archive"] != nil && controls ? FormValues([:]) : nil
        next.maintenanceForm = location.query["maintenance"] != nil && controls
            ? FormValues(["starts_at": MaintenanceContext.startField(.now), "minutes": "60"])
            : nil
        return next
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        next.problem = nil
        let path = "/monitors/\(state.monitorId)"
        switch event.name {
        case "maintenance":
            guard state.maintenanceForm != nil, let member = try await Member.of(conn, in: state.organizationId) else {
                throw LiveError.invalidEvent
            }
            let values = event.values.compactMapValues(\.first)
            do {
                try await MaintenanceContext(member: member, repo: conn.repo(), jobs: conn[JobQueueKey.self]).schedule(
                    state.monitorId, startsAt: MaintenanceContext.parseStart(values["starts_at"] ?? ""),
                    minutes: Int(values["minutes"] ?? "") ?? 0, reason: values["reason"] ?? ""
                )
            } catch let errors as ValidationErrors {
                next.maintenanceForm = FormValues(values, errors: errors)
                return next
            }
            next.maintenanceForm = nil
            next.page = try await MonitorShowView.load(state.monitorId, MonitorsContext(member: member, repo: conn.repo()))
            try LiveNavigation.patch(to: path)
        case "end-maintenance":
            guard let member = try await Member.of(conn, in: state.organizationId),
                  let id = event.values["id"]?.first.flatMap(UUID.init(uuidString:))
            else {
                throw LiveError.invalidEvent
            }
            do {
                try await MaintenanceContext(member: member, repo: conn.repo(), jobs: conn[JobQueueKey.self]).cancel(id)
            } catch let errors as ValidationErrors {
                next.problem = (errors.fieldErrors.values.flatMap { $0 } + errors.modelErrors).joined(separator: ". ")
            }
            next.page = try await MonitorShowView.load(state.monitorId, MonitorsContext(member: member, repo: conn.repo()))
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
        page.maintenanceForm = state.maintenanceForm
        page.problem = state.problem
        return page.render()
    }

    private static func monitorId(_ context: LiveContext) throws -> UUID {
        guard let id = context.parameters["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No monitor here")
        }
        return id
    }
}
