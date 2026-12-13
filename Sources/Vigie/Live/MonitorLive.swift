import Roost

struct MonitorLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let organizationId: UUID
        let monitorId: UUID
        /// `nil` once the reader's membership has ended while the page was open.
        var page: MonitorShowView?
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
        state.page?.render() ?? AccessRemovedView().render()
    }

    private static func monitorId(_ context: LiveContext) throws -> UUID {
        guard let id = context.parameters["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No monitor here")
        }
        return id
    }
}
