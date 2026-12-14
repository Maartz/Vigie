import Roost

/// What the organization page opens over itself, from its URL.
enum OrganizationModal: Sendable {
    case rename(FormValues)
    case newOrganization
    case role(Member, FormValues)
    case deactivate(Member, FormValues)
    case reactivate(Member, FormValues)

    /// The modal of `location`, or nil when it opens none for this reader.
    init?(_ location: LiveLocation, page: OrganizationView) {
        func member(_ key: String) -> Member? {
            location.value(key).flatMap(UUID.init(uuidString:)).flatMap { id in
                page.members.first { $0.membership.id == id }
            }
        }
        if location.query["new"] != nil {
            self = .newOrganization
        } else if !page.canManage {
            return nil
        } else if location.query["rename"] != nil {
            self = .rename(FormValues(["name": page.organization.name]))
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
        case .rename, .newOrganization: nil
        }
    }

    var form: FormValues {
        switch self {
        case let .rename(form), let .role(_, form), let .deactivate(_, form), let .reactivate(_, form): form
        case .newOrganization: FormValues([:])
        }
    }

    /// The same modal, with its form as the reader filled it in.
    func with(_ form: FormValues) -> OrganizationModal {
        switch self {
        case .rename: .rename(form)
        case .newOrganization: self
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
    /// Nobody receives the organization's alerts.
    var noResponder = false
    var modal: OrganizationModal? = nil

    var canManage: Bool {
        me.can(.manageMembers)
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
        case let .role(member, _)?: "Change the role of \(member.user.email)"
        case let .deactivate(member, _)?: "Deactivate \(member.user.email)?"
        case let .reactivate(member, _)?: "Reactivate \(member.user.email)"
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
