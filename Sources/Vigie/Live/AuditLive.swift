import Roost

/// The organization's audit trail, newest first, for admins and observers. It reads the
/// trail again on each change in the organization, and shows Access removed once the
/// reader can no longer see it.
struct AuditLive: LivePage {
    typealias Info = OrganizationEvent

    struct State: Sendable {
        let organizationId: UUID
        /// nil once the reader's membership has ended or no longer shows the trail.
        var events: [AuditEvent]?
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
        return try await State(organizationId: member.organizationId, events: AuditLog.events(of: member.organizationId, in: conn.repo()))
    }

    func handleInfo(_: OrganizationEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        guard let member = try await Member.of(conn, in: state.organizationId), member.can(.viewAudit) else {
            next.events = nil
            return next
        }
        next.events = try await AuditLog.events(of: state.organizationId, in: conn.repo())
        return next
    }

    func render(_ state: State) -> ESWLiveRender {
        state.events.map { AuditView(events: $0).render() } ?? AccessRemovedView().render()
    }
}
