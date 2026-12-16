import Roost

/// The organization's audit trail, a tab of the organization at `/organization/audit`,
/// for admins and observers: newest first, a page at a time (`?page=`), narrowed by the
/// filter its URL carries (see `AuditFilter`). It reads its page again on each change in
/// the organization, and shows Access removed once the reader can no longer see it.
struct AuditLive: LivePage {
    typealias Info = OrganizationEvent

    struct State: Sendable {
        let organizationId: UUID
        var organization: Organization?
        /// nil once the reader's membership has ended or no longer shows the trail.
        var events: [AuditEvent]?
        var pagination = Pagination(size: AuditLog.pageSize)
        var filter = AuditFilter()
        /// Everyone who has been a member, for "Who".
        var people: [(value: String, label: String)] = []
        /// Admins also see the API tokens tab.
        var canManage = false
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
        return try await Self.load(State(organizationId: member.organizationId), as: member, page: 1, conn)
    }

    /// The URL says it all: a filter key it leaves out isn't applied, and without
    /// `?page=` the log starts at its first page.
    func handleParams(_ location: LiveLocation, state: State, conn: Connection) async throws -> State {
        let filter = AuditFilter(location)
        let page = location.value("page").flatMap(Int.init) ?? 1
        guard state.events != nil, page != state.pagination.number || filter != state.filter else {
            return state
        }
        guard let member = try await Member.of(conn, in: state.organizationId), member.can(.viewAudit) else {
            var next = state
            next.events = nil
            return next
        }
        var next = state
        next.filter = filter
        return try await Self.load(next, as: member, page: page, conn)
    }

    /// The filter bar, as the reader types or picks: the URL follows, without a history
    /// entry per keystroke, and `handleParams` reads the log again.
    func handleEvent(_ event: LiveEvent, state: State, conn _: Connection) async throws -> State {
        switch event.name {
        case "filter":
            let values = event.values.compactMapValues(\.first)
            let filter = AuditFilter { values[$0] }
            if filter != state.filter {
                try LiveNavigation.patch(to: filter.path(), replace: true)
            }
        case "clear-filters":
            try LiveNavigation.patch(to: AuditFilter().path(), replace: true)
        default:
            throw LiveError.invalidEvent
        }
        return state
    }

    private static func load(_ state: State, as member: Member, page: Int, _ conn: Connection) async throws -> State {
        var next = state
        let repo = conn.repo()
        (next.events, next.pagination) = try await AuditLog.page(page, of: state.organizationId, matching: state.filter, in: repo)
        next.organization = try await repo.get(Organization.self, id: state.organizationId)
        next.people = try await OrganizationsContext(member: member, repo: repo).members()
            .sorted { $0.user.displayName.localizedCaseInsensitiveCompare($1.user.displayName) == .orderedAscending }
            .map { (value: $0.user.id.uuidString, label: $0.user.displayName) }
        next.canManage = member.can(.manageMembers)
        return next
    }

    func handleInfo(_: OrganizationEvent, state: State, conn: Connection) async throws -> State {
        var next = state
        guard let member = try await Member.of(conn, in: state.organizationId), member.can(.viewAudit) else {
            next.events = nil
            return next
        }
        return try await Self.load(next, as: member, page: state.pagination.number, conn)
    }

    func render(_ state: State) -> ESWLiveRender {
        guard let events = state.events else { return AccessRemovedView().render() }
        return AuditView(
            events: events, pagination: state.pagination, filter: state.filter, people: state.people,
            organizationName: state.organization?.name ?? "Organization", canManage: state.canManage,
            exportPath: state.filter.exportPath(start: state.organization?.createdAt ?? .now, today: .now)
        ).render()
    }
}
