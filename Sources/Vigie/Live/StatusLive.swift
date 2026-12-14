import Roost

/// An organization's public status page: its monitors, live, the incidents its responders
/// told the outside about, and a form to get those updates by email.
struct StatusLive: LivePage {
    typealias Info = MonitorEvent

    struct State: Sendable {
        let organizationId: UUID
        var page: StatusPage
        var form = FormValues([:])
        /// What subscribing did.
        var notice: String?
    }

    func title(_ state: State) -> String? {
        "\(state.page.organization.name) status"
    }

    func topics(_: Connection, context: LiveContext) throws -> [String] {
        try [MonitorEvent.topic(Self.organizationId(context))]
    }

    func mount(_ conn: Connection, context: LiveContext) async throws -> State {
        let organizationId = try Self.organizationId(context)
        return try await State(organizationId: organizationId, page: StatusPage.load(organizationId, repo: conn.repo()))
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        guard event.name == "subscribe" else { throw LiveError.invalidEvent }
        var next = state
        next.notice = nil
        let values = event.values.compactMapValues(\.first)
        do {
            try await StatusPage.subscribe(values["email"] ?? "", to: state.organizationId, repo: conn.repo(), mailer: conn.mailer)
        } catch let errors as ValidationErrors {
            next.form = FormValues(values, errors: errors)
            return next
        }
        next.form = FormValues([:])
        next.notice = "Check your inbox: confirm with the link we sent you. Nothing is sent until you do."
        return next
    }

    /// A check, or an update a responder published: the page reads everything again.
    func handleInfo(_: MonitorEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        next.page = try await StatusPage.load(state.organizationId, repo: conn.repo())
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        StatusLiveView(page: state.page, form: state.form, notice: state.notice).render()
    }

    private static func organizationId(_ context: LiveContext) throws -> UUID {
        guard let id = context.parameters["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No status page here")
        }

        return id
    }
}
