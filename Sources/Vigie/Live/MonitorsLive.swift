import Roost

struct MonitorsLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let scopeId: UUID
        var monitors: [MonitorHistory]
        var form = FormValues([:])
    }

    func topics(_ conn: Connection, context _: LiveContext) throws -> [String] {
        try [MonitorEvent.topic(Self.currentUserID(conn))]
    }

    func handleInfo(_: MonitorEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        next.monitors = try await Self.history(MonitorsContext(repo: conn.repo(), userId: state.scopeId))
        return next
    }

    func mount(_ conn: Connection, context _: LiveContext) async throws -> State {
        let scopeId = try Self.currentUserID(conn)
        return try await State(scopeId: scopeId, monitors: Self.history(MonitorsContext(conn)))
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        // The page belongs to the user who opened it.
        guard try Self.currentUserID(conn) == state.scopeId else { throw LiveError.unauthorized }
        let context = try MonitorsContext(conn)
        var next = state
        switch event.name {
        case "validate", "save":
            let values = event.values.compactMapValues(\.first)
            do {
                let changes = try FormValues(values).decode(Monitor.editable)
                if event.name == "save" {
                    _ = try await context.create(changes)
                    next.monitors = try await Self.history(context)
                    next.form = FormValues([:])
                } else {
                    _ = try await Monitor.validate(changes)
                    next.form = FormValues(values)
                }
            } catch let errors as ValidationErrors {
                next.form = FormValues(values, errors: errors)
            }
        case "delete":
            guard let id = event.value("id").flatMap(UUID.init(uuidString:)) else { throw LiveError.invalidEvent }
            try await context.delete(id)
            next.monitors = try await Self.history(context)
        default:
            throw LiveError.invalidEvent
        }
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        MonitorsLiveView(monitors: state.monitors, form: state.form, userId: state.scopeId).render()
    }

    private static func currentUserID(_ conn: Connection) throws -> UUID {
        guard let id = conn.authenticatedUserID.flatMap(UUID.init(uuidString:)) else { throw LiveError.unauthorized }
        return id
    }

    private static func history(_ context: MonitorsContext) async throws -> [MonitorHistory] {
        try await context.history(since: .now.addingTimeInterval(-3600))
    }
}
