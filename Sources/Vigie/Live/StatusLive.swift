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
        /// When `page` was read.
        var loadedAt = Date.now
    }

    func title(_ state: State) -> String? {
        "\(StatusLiveView(page: state.page).kicker) · \(state.page.organization.name) status"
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
    func handleInfo(_ event: MonitorEvent, state: State, conn: Connection) async throws -> State {
        // With many monitors, a check arrives every second or so: one that changes no status
        // waits for the next after `Self.calm`. A status that changes shows at once.
        let now = Date.now
        if !event.statusChanged, now.timeIntervalSince(state.loadedAt) < Self.calm {
            return state
        }
        var next = state
        next.page = try await StatusPage.load(state.organizationId, repo: conn.repo())
        next.loadedAt = now
        return next
    }

    /// How long the page keeps what it shows before a check that changes no status reads it again.
    static let calm: TimeInterval = 10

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
