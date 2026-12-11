import Roost

struct StatusLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let userId: UUID
        var monitors: [MonitorHistory]
    }

    func topics(_: Connection, context: LiveContext) throws -> [String] {
        try [MonitorEvent.topic(Self.userId(context))]
    }

    func mount(_ conn: Connection, context: LiveContext) async throws -> State {
        let userId = try Self.userId(context)
        return try await State(userId: userId, monitors: Self.history(userId, conn))
    }

    func handleEvent(_: LiveEvent, state _: State, conn _: Connection) async throws -> State {
        throw LiveError.invalidEvent
    }

    func handleInfo(_: MonitorEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        next.monitors = try await Self.history(state.userId, conn)
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        StatusLiveView(monitors: state.monitors).render()
    }

    private static func userId(_ context: LiveContext) throws -> UUID {
        guard let id = context.parameters["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No status page here")
        }

        return id
    }

    private static func history(_ userId: UUID, _ conn: Connection) async throws -> [MonitorHistory] {
        try await MonitorsContext(repo: conn.repo(), userId: userId).history(since: .now.addingTimeInterval(-3600))
    }
}
