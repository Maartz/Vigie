import Roost

/// An incident's war room. Every member of the incident's organization follows its feed
/// live; admins and responders take the incident, hand it on in the modal `?handover`
/// opens, write internal notes, publish updates for the status page and its subscribers,
/// and close it with its cause in the modal `?close` opens. Who has the room open shows through `IncidentChannel`.
struct IncidentLive: LivePage {
    typealias Info = IncidentEvent

    struct State: Sendable {
        let incidentId: UUID
        let organizationId: UUID
        /// nil once the reader's membership has ended while the room was open.
        var page: IncidentView?
        var closeForm: FormValues?
        var handoverForm: FormValues?
        var noteForm = FormValues([:])
        /// nil until the reader fills it in: the view picks the likely stage.
        var publicForm: FormValues?
        /// Why the last action failed, outside a form, such as taking it twice.
        var problem: String?
    }

    func title(_ state: State) -> String? {
        state.page.map { "\($0.monitor.name) incident" } ?? "Access removed"
    }

    func topics(_: Connection, context: LiveContext) throws -> [String] {
        try [IncidentEvent.topic(Self.incidentId(context))]
    }

    func mount(_ conn: Connection, context: LiveContext) async throws -> State {
        let id = try Self.incidentId(context)
        let incidents = try await IncidentsContext(conn, incident: id)
        return try await State(
            incidentId: id, organizationId: incidents.member.organizationId,
            page: IncidentView(room: incidents.room(id), me: incidents.member)
        )
    }

    /// `?close` and `?handover` open their modal for whoever acts, while the incident is open.
    func handleParams(_ location: LiveLocation, state: State, conn _: Connection) async throws -> State {
        var next = state
        next.closeForm = location.query["close"] != nil && state.page?.canAct == true ? FormValues([:]) : nil
        next.handoverForm = location.query["handover"] != nil && state.page?.canHandOver == true ? FormValues([:]) : nil
        return next
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        next.problem = nil
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            next.page = nil
            return next
        }
        let incidents = IncidentsContext(member: member, repo: conn.repo())
        let values = event.values.compactMapValues(\.first)
        let path = "/incidents/\(state.incidentId)"
        do {
            switch event.name {
            case "take":
                try await incidents.take(state.incidentId)
            case "note":
                try await incidents.note(state.incidentId, values["body"] ?? "")
                next.noteForm = FormValues([:])
            case "publish":
                guard let stage = values["stage"].flatMap(StatusUpdate.Stage.init(rawValue:)) else { throw LiveError.invalidEvent }
                let update = try await incidents.publish(state.incidentId, stage: stage, message: values["message"] ?? "")
                next.publicForm = nil
                do {
                    try await StatusPage.notify(update, repo: conn.repo(), mailer: conn.mailer, jobs: conn[JobQueueKey.self])
                } catch {
                    next.problem = "Published, but some subscribers' emails didn't go out."
                }
            case "handover":
                guard state.handoverForm != nil else { throw LiveError.invalidEvent }
                guard let to = event.value("to", as: UUID.self) else {
                    var errors = ValidationErrors()
                    errors.add(field: "to", "Choose who gets it")
                    throw errors
                }
                try await incidents.handOver(state.incidentId, to: to, note: values["note"] ?? "")
                next.handoverForm = nil
                // The outbox sends the email; the retry job tries again if this fails.
                try? await MonitorAlert.deliverPending(repo: conn.repo(), mailer: conn.mailer, jobs: conn[JobQueueKey.self])
                try LiveNavigation.patch(to: path)
            case "close":
                guard state.closeForm != nil else { throw LiveError.invalidEvent }
                try await incidents.close(state.incidentId, cause: values["cause"] ?? "")
                next.closeForm = nil
                try LiveNavigation.patch(to: path)
            case "close-modal":
                try LiveNavigation.patch(to: path)
                return next
            default:
                throw LiveError.invalidEvent
            }
        } catch let errors as ValidationErrors {
            switch event.name {
            case "note": next.noteForm = FormValues(values, errors: errors)
            case "publish": next.publicForm = FormValues(values, errors: errors)
            case "close": next.closeForm = FormValues(values, errors: errors)
            case "handover": next.handoverForm = FormValues(values, errors: errors)
            default: next.problem = (errors.fieldErrors.values.flatMap { $0 } + errors.modelErrors).joined(separator: ". ")
            }
            return next
        }
        next.page = try await IncidentView(room: incidents.room(state.incidentId), me: member)
        return next
    }

    /// Someone wrote in the room, or Vigie did: the page reads the feed again, and checks
    /// that its reader is still a member.
    func handleInfo(_: IncidentEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            next.page = nil
            next.closeForm = nil
            return next
        }
        let incidents = IncidentsContext(member: member, repo: conn.repo())
        next.page = try await IncidentView(room: incidents.room(state.incidentId), me: member)
        if next.page?.canAct != true {
            next.closeForm = nil
            next.handoverForm = nil
        }
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        guard var page = state.page else { return AccessRemovedView().render() }
        page.closeForm = state.closeForm
        page.handoverForm = state.handoverForm
        page.noteForm = state.noteForm
        page.publicForm = state.publicForm
        page.problem = state.problem
        return page.render()
    }

    private static func incidentId(_ context: LiveContext) throws -> UUID {
        guard let id = context.parameter("id", as: UUID.self) else {
            throw NexusHTTPError(.notFound, message: "No incident here")
        }
        return id
    }
}
