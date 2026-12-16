import Roost

/// The current organization, in tabs: its members at `/organization`, who is on call and its
/// escalation at `/organization/on-call`, and, for admins, its API tokens at
/// `/organization/tokens`. The audit log is a tab too, but a page of its own (`AuditLive`).
/// Every member reads it. Admins rename it, set its rotation and escalation, invite people
/// and change members in modals the URL opens over a tab: `?rename`, `?rotation`,
/// `?remove-rotation`, `?escalation`, `?invite`, `?revoke=<invitation>`,
/// `?role=<membership>`, `?deactivate=<membership>`, `?reactivate=<membership>`, `?token`
/// and `?revoke-token=<token>`. Anyone can start a new organization from `?new`, and
/// responders and admins cover a shift from `?cover`. Admins set the on-call channel from
/// `?channel`, and the Twilio account texts go out from, from `?texts`.
struct OrganizationLive: LivePage {
    typealias Info = OrganizationEvent

    struct State: Sendable {
        let organizationId: UUID
        /// nil once the reader's membership has ended while the page was open.
        var page: OrganizationView?
        var modal: OrganizationModal?
        /// From the URL's path: `/organization`, `/organization/on-call` or `/organization/tokens`.
        var tab = OrganizationTab.members
        var notice: String?
        var problem: String?
    }

    func title(_ state: State) -> String? {
        state.page?.organization.name ?? "Access removed"
    }

    func topics(_ conn: Connection, context _: LiveContext) throws -> [String] {
        guard let organizationId = conn.currentOrganizationID else {
            throw NexusHTTPError(.forbidden, message: "You're not a member of any organization")
        }
        return [OrganizationEvent.topic(organizationId)]
    }

    func mount(_ conn: Connection, context _: LiveContext) async throws -> State {
        let member = try await Member.current(conn)
        return try await State(organizationId: member.organizationId, page: Self.load(member, conn))
    }

    /// Opens the modal of the URL. A URL that opens nothing, such as a member who isn't
    /// there or an admin's modal for someone else, shows the page alone.
    func handleParams(_ location: LiveLocation, state: State, conn _: Connection) async throws -> State {
        var next = state
        next.tab = OrganizationTab(path: location.path)
        if next.tab == .tokens, state.page?.canManage != true {
            // Only admins have API tokens.
            try LiveNavigation.patch(to: OrganizationTab.members.path, replace: true)
            next.tab = .members
        }
        next.modal = state.page.flatMap { OrganizationModal(location, page: $0) }
        return next
    }

    /// Another admin changed something: the page reads it again, and a modal about a
    /// member who changed meanwhile closes.
    func handleInfo(_: OrganizationEvent, state: State, conn: Connection) async throws -> State {
        var next = try await Self.reload(state, conn)
        next.modal = next.page.flatMap { page in state.modal?.refreshed(in: page) }
        return next
    }

    func handleEvent(_ event: LiveEvent, state: State, conn: Connection) async throws -> State {
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            return State(organizationId: state.organizationId)
        }
        let organizations = OrganizationsContext(conn, member: member)
        let values = event.values.compactMapValues(\.first)
        let reason = values["reason"] ?? ""
        var next = state
        next.notice = nil
        next.problem = nil
        do {
            switch (event.name, state.modal) {
            case ("invite", .invite?):
                let (invitation, _) = try await organizations.invite(
                    email: values["email"] ?? "", role: Self.role(values), external: values["external"] == "true", by: member
                )
                next.notice = "Invitation sent to \(invitation.email)."
            case ("resend", _):
                guard let id = event.value("id", as: UUID.self),
                      let invitation = state.page?.invitations.first(where: { $0.id == id })
                else { throw LiveError.invalidEvent }
                do {
                    try await organizations.invite(email: invitation.email, role: invitation.role, external: invitation.external, by: member)
                } catch let errors as ValidationErrors {
                    next.problem = (errors.fieldErrors.values.flatMap { $0 } + errors.modelErrors).joined(separator: ". ")
                    return next
                }
                next.notice = "Invitation sent again to \(invitation.email)."
            case let ("revoke", .revoke(invitation)?):
                try await organizations.revokeInvitation(invitation.id, by: member)
                next.notice = "The invitation to \(invitation.email) no longer works."
            case ("rename", .rename?):
                _ = try await OrganizationsContext(repo: conn.repo()).rename(state.organizationId, to: values["name"] ?? "", by: member)
            case ("escalation", .escalation?):
                let minutes = values["minutes"] ?? ""
                guard minutes == "off" || Int(minutes) != nil else { throw LiveError.invalidEvent }
                try await OrganizationsContext(repo: conn.repo()).setEscalation(
                    state.organizationId, to: Int(minutes), by: member, jobs: conn[JobQueueKey.self]
                )
            case ("save-rotation", .rotation?):
                guard let cadence = values["cadence"].flatMap(OnCallSchedule.Cadence.init(rawValue:)) else {
                    throw LiveError.invalidEvent
                }
                var places: [UUID: Int] = [:]
                for teammate in state.page?.eligible ?? [] {
                    places[teammate.id] = values["place-\(teammate.id)"].flatMap { Int($0) }
                }
                try await OnCallContext(member: member, repo: conn.repo()).save(
                    cadence: cadence, weekday: values["weekday"].flatMap { Int($0) }, minute: Self.minute(values["minute"] ?? ""),
                    timeZone: values["time_zone"] ?? "", members: OnCallContext.members(byPlace: places)
                )
            case ("remove-rotation", .removeRotation?):
                try await OnCallContext(member: member, repo: conn.repo()).removeRotation()
            case ("cover", .cover?):
                // Times read in the rotation's zone; only admins pick someone other than themselves.
                let zone = state.page?.schedule?.timeZone ?? TimeZone(identifier: OnCallContext.defaultTimeZone)!
                let user = member.can(.manageOnCall) ? values["user_id"].flatMap(UUID.init(uuidString:)) : member.user.id
                guard let user else { throw LiveError.invalidEvent }
                try await OnCallContext(member: member, repo: conn.repo(), jobs: conn[JobQueueKey.self]).cover(
                    by: user, from: OnCallContext.parseField(values["starts_at"] ?? "", in: zone),
                    to: OnCallContext.parseField(values["ends_at"] ?? "", in: zone)
                )
            case ("remove-cover", _):
                guard let id = event.value("id", as: UUID.self) else { throw LiveError.invalidEvent }
                try await OnCallContext(member: member, repo: conn.repo(), jobs: conn[JobQueueKey.self]).removeCover(id)
            case ("texts", .texts?):
                try await OnCallContext(member: member, repo: conn.repo()).setTexts(
                    sid: values["sid"] ?? "", token: values["token"] ?? "", from: values["from"] ?? ""
                )
            case ("remove-texts", .texts?):
                try await OnCallContext(member: member, repo: conn.repo()).removeTexts()
            case ("channel", .channel?):
                try await OnCallContext(member: member, repo: conn.repo()).setChannel(values["url"] ?? "")
            case ("create-token", .newToken?):
                let access = values["access"].flatMap(ApiToken.Access.init(rawValue:)) ?? .read
                let (token, secret) = try await organizations.createToken(name: values["name"] ?? "", access: access)
                // The modal stays open, on the secret: closing it is the reader's move.
                next.modal = .tokenCreated(name: token.name, secret: secret)
                return try await Self.reload(next, conn)
            case let ("revoke-token", .revokeToken(token)?):
                try await organizations.revokeToken(token.id)
                next.notice = "The token “\(token.name)” no longer works."
            case let ("change_role", .role(target, _)?):
                try await organizations.changeRole(
                    target.membership.id, to: Self.role(values), external: values["external"] == "true", reason: reason
                )
            case let ("deactivate", .deactivate(target, _)?):
                try await organizations.deactivate(target.membership.id, reason: reason)
            case let ("reactivate", .reactivate(target, _)?):
                try await organizations.reactivate(target.membership.id, as: Self.role(values), reason: reason)
            case ("close-modal", _):
                try LiveNavigation.patch(to: state.tab.path)
                return state
            default:
                throw LiveError.invalidEvent
            }
        } catch let errors as ValidationErrors {
            next.modal = state.modal?.with(FormValues(values, errors: errors))
            return next
        }
        if state.modal != nil {
            try LiveNavigation.patch(to: state.tab.path)
        }
        return try await Self.reload(next, conn)
    }

    func render(_ state: State) -> ESWLiveRender {
        guard var page = state.page else { return AccessRemovedView().render() }
        page.modal = state.modal
        // A reader who stopped being admin leaves the tokens tab.
        page.tab = state.tab == .tokens && !page.canManage ? .members : state.tab
        page.notice = state.notice
        page.problem = state.problem
        return page.render()
    }

    private static func role(_ values: [String: String]) throws -> Membership.Role {
        guard let role = values["role"].flatMap(Membership.Role.init(rawValue:)) else { throw LiveError.invalidEvent }
        return role
    }

    /// The minutes since midnight of a time field's "09:00", or -1, which the rotation refuses.
    private static func minute(_ text: String) -> Int {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, (0..<60).contains(parts[1]) else { return -1 }
        return parts[0] * 60 + parts[1]
    }

    private static func reload(_ state: State, _ conn: Connection) async throws -> State {
        var next = state
        guard let member = try await Member.of(conn, in: state.organizationId) else {
            next.page = nil
            next.modal = nil
            return next
        }
        next.page = try await load(member, conn)
        return next
    }

    private static func load(_ member: Member, _ conn: Connection) async throws -> OrganizationView {
        let repo = conn.repo()
        guard let organization = try await repo.get(Organization.self, id: member.organizationId) else {
            throw NexusHTTPError(.notFound, message: "No organization here")
        }
        let organizations = OrganizationsContext(member: member, repo: repo)
        let invitations = member.can(.manageMembers) ? try await organizations.openInvitations(in: organization.id) : []
        let tokens = member.can(.manageMembers) ? try await organizations.tokens() : []
        let onCall = OnCallContext(member: member, repo: repo)
        return try await OrganizationView(
            organization: organization, members: organizations.members(), me: member, invitations: invitations,
            noResponder: !organizations.hasActiveResponder(), tokens: tokens.map { TokenRow(token: $0.token, creator: $0.creator) },
            schedule: onCall.schedule(), eligible: member.can(.manageOnCall) ? onCall.eligible() : [],
            // Since yesterday: the timeline starts at today's midnight.
            onCall: onCall.now(), covers: onCall.covers(from: Date.now.addingTimeInterval(-86400))
        )
    }
}
