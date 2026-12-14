import Roost

/// The organization's audit trail, newest first and 50 to a page (`?page=`), for admins
/// and observers. It reads its page again on each change in the organization, and shows
/// Access removed once the reader can no longer see it.
struct AuditLive: LivePage {
    typealias Info = OrganizationEvent

    struct State: Sendable {
        let organizationId: UUID
        /// nil once the reader's membership has ended or no longer shows the trail.
        var events: [AuditEvent]?
        var pagination = Pagination(size: AuditLog.pageSize)
    }

    func title(_ state: State) -> String? {
        state.events == nil ? "Access removed" : "Audit log"
    }

    func topics(_ conn: Connection, context _: LiveContext) throws -> [String] {
        guard let organizationId = conn.currentOrganizationID else {
            throw NexusHTTPError(.forbidden, message: "You're not a member of any organization")
        }
        return [OrganizationEvent.topic(organizationId)]
    }

    func mount(_ conn: Connection, context _: LiveContext) async throws -> State {
        let member = try await Member.current(conn)
        guard member.can(.viewAudit) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't show the audit log")
        }
        return try await Self.load(State(organizationId: member.organizationId), page: 1, conn)
    }

    func handleParams(_ location: LiveLocation, state: State, conn: Connection) async throws -> State {
        guard state.events != nil, let page = location.value("page").flatMap(Int.init), page != state.pagination.number else {
            return state
        }
        return try await Self.load(state, page: page, conn)
    }

    private static func load(_ state: State, page: Int, _ conn: Connection) async throws -> State {
        var next = state
        (next.events, next.pagination) = try await AuditLog.page(page, of: state.organizationId, in: conn.repo())
        return next
    }

    func handleInfo(_: OrganizationEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        guard let member = try await Member.of(conn, in: state.organizationId), member.can(.viewAudit) else {
            next.events = nil
            return next
        }
        return try await Self.load(next, page: state.pagination.number, conn)
    }

    func render(_ state: State) -> ESWLiveRender {
        state.events.map { AuditView(events: $0, pagination: state.pagination).render() } ?? AccessRemovedView().render()
    }
}
