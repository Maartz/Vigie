import Roost

/// What the organization page opens over itself, from its URL.
enum OrganizationModal: Sendable {
    case rename(FormValues)
    case newOrganization
    case role(Member, FormValues)
    case deactivate(Member, FormValues)
    case reactivate(Member, FormValues)
    case invite(FormValues)
    case revoke(Invitation)
    case escalation(FormValues)
    case newToken(FormValues)
    /// The token just created, whose secret shows this once.
    case tokenCreated(name: String, secret: String)
    case revokeToken(ApiToken)

    /// The modal of `location`, or nil when it opens none for this reader.
    init?(_ location: LiveLocation, page: OrganizationView) {
        func member(_ key: String) -> Member? {
            location.value(key, as: UUID.self).flatMap { id in
                page.members.first { $0.membership.id == id }
            }
        }
        if location.query["new"] != nil {
            self = .newOrganization
        } else if !page.canManage {
            return nil
        } else if location.query["invite"] != nil {
            self = .invite(FormValues(["role": Membership.Role.responder.rawValue]))
        } else if let invitation = location.value("revoke", as: UUID.self).flatMap({ id in
            page.invitations.first { $0.id == id }
        }) {
            self = .revoke(invitation)
        } else if location.query["rename"] != nil {
            self = .rename(FormValues(["name": page.organization.name]))
        } else if location.query["escalation"] != nil {
            self = .escalation(FormValues(["minutes": page.organization.escalationMinutes.map(String.init) ?? "off"]))
        } else if location.query["token"] != nil {
            self = .newToken(FormValues(["access": ApiToken.Access.read.rawValue]))
        } else if let row = location.value("revoke-token", as: UUID.self).flatMap({ id in
            page.tokens.first { $0.token.id == id }
        }) {
            self = .revokeToken(row.token)
        } else if let target = member("role"), target.membership.isActive {
            self = .role(target, FormValues(["role": target.role.rawValue, "external": target.membership.external ? "true" : ""]))
        } else if let target = member("deactivate"), target.membership.isActive {
            self = .deactivate(target, FormValues([:]))
        } else if let target = member("reactivate"), !target.membership.isActive {
            self = .reactivate(target, FormValues(["role": target.role.rawValue]))
        } else {
            return nil
        }
    }

    /// The member the modal is about.
    var target: Member? {
        switch self {
        case let .role(member, _), let .deactivate(member, _), let .reactivate(member, _): member
        case .rename, .newOrganization, .invite, .revoke, .escalation, .newToken, .tokenCreated, .revokeToken: nil
        }
    }

    var form: FormValues {
        switch self {
        case let .rename(form), let .role(_, form), let .deactivate(_, form), let .reactivate(_, form), let .invite(form),
             let .escalation(form), let .newToken(form): form
        case .newOrganization, .revoke, .tokenCreated, .revokeToken: FormValues([:])
        }
    }

    /// The same modal, with its form as the reader filled it in.
    func with(_ form: FormValues) -> OrganizationModal {
        switch self {
        case .rename: .rename(form)
        case .newOrganization, .revoke, .tokenCreated, .revokeToken: self
        case .newToken: .newToken(form)
        case .invite: .invite(form)
        case .escalation: .escalation(form)
        case let .role(member, _): .role(member, form)
        case let .deactivate(member, _): .deactivate(member, form)
        case let .reactivate(member, _): .reactivate(member, form)
        }
    }

    /// The same modal on fresh data, or nil if the reader can't use it anymore or its
    /// member changed in a way that ends it.
    func refreshed(in page: OrganizationView) -> OrganizationModal? {
        if case .newOrganization = self { return self }
        guard page.canManage else { return nil }
        if case let .revoke(invitation) = self {
            return page.invitations.first { $0.id == invitation.id }.map(OrganizationModal.revoke)
        }
        if case let .revokeToken(token) = self {
            return page.tokens.first { $0.token.id == token.id }.map { .revokeToken($0.token) }
        }
        guard let target else { return self }
        guard let fresh = page.members.first(where: { $0.membership.id == target.membership.id }) else { return nil }
        switch self {
        case .role where fresh.membership.isActive: return .role(fresh, form)
        case .deactivate where fresh.membership.isActive: return .deactivate(fresh, form)
        case .reactivate where !fresh.membership.isActive: return .reactivate(fresh, form)
        default: return nil
        }
    }
}

@ESWTemplate("organization.live.hesw")
struct OrganizationView {
    static let roles = [(value: "admin", label: "Admin"), (value: "responder", label: "Responder"), (value: "observer", label: "Observer")]

    let organization: Organization
    /// Everyone who has been a member, the active ones first.
    let members: [Member]
    /// The reader.
    let me: Member
    /// The open invitations, which only admins see.
    var invitations: [Invitation] = []
    /// Nobody receives the organization's alerts.
    var noResponder = false
    /// The live API tokens, which only admins see.
    var tokens: [TokenRow] = []
    var modal: OrganizationModal? = nil
    /// The tab open: members, escalation or API tokens.
    var tab = OrganizationTab.members
    /// What the last action did, such as sending an invitation.
    var notice: String? = nil
    /// Why the last action failed, outside a modal.
    var problem: String? = nil

    var canManage: Bool {
        me.can(.manageMembers)
    }

    var canViewAudit: Bool {
        me.can(.viewAudit)
    }

    /// Where closing a modal goes: the tab it opened over.
    var tabPath: String {
        tab.path
    }

    var onMembers: Bool {
        tab == .members
    }

    var onEscalation: Bool {
        tab == .escalation
    }

    var onTokens: Bool {
        tab == .tokens && canManage
    }

    /// The active responders: they get every incident and certificate alert.
    var responders: [Member] {
        active.filter { $0.role == .responder }
    }

    var admins: [Member] {
        active.filter { $0.role == .admin }
    }

    /// "Ada, Bob and Cy", in English whatever the server's locale.
    func names(_ members: [Member]) -> String {
        let names = members.map(\.user.displayName)
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    var active: [Member] {
        members.filter(\.membership.isActive)
    }

    var deactivated: [Member] {
        members.filter { !$0.membership.isActive }
    }

    var headcount: String {
        active.count == 1 ? "1 active member" : "\(active.count) active members"
    }

    var modalTitle: String {
        switch modal {
        case .rename?: "Rename the organization"
        case .newOrganization?: "New organization"
        case let .role(member, _)?: "Change the role of \(member.user.displayName)"
        case let .deactivate(member, _)?: "Deactivate \(member.user.displayName)?"
        case let .reactivate(member, _)?: "Reactivate \(member.user.displayName)"
        case .invite?: "Invite a member"
        case let .revoke(invitation)?: "Revoke the invitation to \(invitation.email)?"
        case .escalation?: "Escalation"
        case .newToken?: "New API token"
        case let .tokenCreated(name, _)?: "Token “\(name)” created"
        case let .revokeToken(token)?: "Revoke the token “\(token.name)”?"
        case nil: ""
        }
    }

    var isRenaming: Bool {
        if case .rename? = modal { true } else { false }
    }

    var isStarting: Bool {
        if case .newOrganization? = modal { true } else { false }
    }

    var changingRole: Bool {
        if case .role? = modal { true } else { false }
    }

    var deactivating: Bool {
        if case .deactivate? = modal { true } else { false }
    }

    var reactivating: Bool {
        if case .reactivate? = modal { true } else { false }
    }

    var inviting: Bool {
        if case .invite? = modal { true } else { false }
    }

    var revoking: Bool {
        if case .revoke? = modal { true } else { false }
    }

    var settingEscalation: Bool {
        if case .escalation? = modal { true } else { false }
    }

    var creatingToken: Bool {
        if case .newToken? = modal { true } else { false }
    }

    var revokingToken: Bool {
        if case .revokeToken? = modal { true } else { false }
    }

    /// The secret of the token just created, shown once.
    var createdSecret: String? {
        if case let .tokenCreated(_, secret)? = modal { secret } else { nil }
    }

    static let accessOptions = ApiToken.Access.allCases.map { (value: $0.rawValue, label: $0.name) }

    /// The origin the API answers on, for the examples.
    var apiBase: String {
        (try? Roost.url("/api/v1")) ?? "/api/v1"
    }

    var curlExample: String {
        "curl -H \"Authorization: Bearer vig_…\" \(apiBase)/monitors"
    }

    let maintenanceExample = #"{"minutes": 30, "reason": "Deploy"}"#

    static let escalationOptions = Organization.escalationChoices.map { (value: String($0), label: "\($0) minutes") }
        + [(value: "off", label: "Never")]

    /// What happens to an incident nobody takes.
    var escalationText: String {
        guard let minutes = organization.escalationMinutes else {
            return "Off: Vigie never alerts the admins about an incident nobody takes."
        }
        return "When nobody takes an incident within \(minutes) minutes of its opening and its monitor is still down, Vigie alerts the admins by mail, once."
    }

    /// "Invited by ada@acme.test · expires Dec 20, 2026", or "Expired".
    func status(_ invitation: Invitation) -> String {
        let inviter = members.first { $0.user.id == invitation.invitedBy }?.user.email ?? "an admin"
        guard invitation.isPending() else { return "Invited by \(inviter) · expired" }
        return "Invited by \(inviter) · expires \(invitation.expiresAt.formatted(date: .abbreviated, time: .omitted))"
    }

    var form: FormValues {
        modal?.form ?? FormValues([:])
    }

    /// The rules that refused the change, such as the last admin's.
    var refusals: [String] {
        form.errors.modelErrors
    }

    func roleName(_ role: Membership.Role) -> String {
        role.rawValue.capitalized
    }

    func since(_ member: Member) -> String {
        (member.membership.deactivatedAt ?? member.membership.createdAt).formatted(date: .abbreviated, time: .omitted)
    }

    func isMe(_ member: Member) -> Bool {
        member.user.id == me.user.id
    }
}

/// A live API token on the organization page.
struct TokenRow: Sendable {
    let token: ApiToken
    let creator: String

    var access: String {
        token.access.name
    }

    /// "Used 3 min ago", or "Never used".
    var usage: String {
        token.lastUsedAt.map { "Used \($0.elapsed) ago" } ?? "Never used"
    }

    var created: String {
        "By \(creator), \(token.createdAt.formatted(date: .abbreviated, time: .omitted))"
    }
}
