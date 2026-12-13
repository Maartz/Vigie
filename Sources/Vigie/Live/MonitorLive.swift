import Roost

struct MonitorLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let userId: UUID
        let monitorId: UUID
        var page: MonitorShowView
    }

    func title(_ state: State) -> String? {
        state.page.monitor.name
    }

    func topics(_ conn: Connection, context _: LiveContext) throws -> [String] {
        try [MonitorEvent.topic(Self.currentUserID(conn))]
    }

    func mount(_ conn: Connection, context: LiveContext) async throws -> State {
        guard let id = context.parameters["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No monitor here")
        }
        let userId = try Self.currentUserID(conn)
        return try await State(userId: userId, monitorId: id, page: Self.page(id, MonitorsContext(conn)))
    }

    func handleInfo(_: MonitorEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        next.page = try await Self.page(state.monitorId, MonitorsContext(repo: conn.repo(), userId: state.userId))
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        state.page.render()
    }

    /// The page's data, read again on each check, so the last 24 hours slide along.
    private static func page(_ id: UUID, _ monitors: MonitorsContext) async throws -> MonitorShowView {
        let monitor = try await monitors.get(id)
        let since = Date.now.addingTimeInterval(-24 * 3600)
        return try await MonitorShowView(
            monitor: monitor, incidents: monitors.incidents(of: monitor),
            checks: monitors.checks(of: monitor, since: since), since: since,
            certificate: monitors.certificate(of: monitor)
        )
    }

    private static func currentUserID(_ conn: Connection) throws -> UUID {
        guard let id = conn.authenticatedUserID.flatMap(UUID.init(uuidString:)) else { throw LiveError.unauthorized }
        return id
    }
}
