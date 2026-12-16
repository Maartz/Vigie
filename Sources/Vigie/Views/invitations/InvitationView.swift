import Roost

@ESWTemplate("invitation.esw")
struct InvitationView {
    enum Kind {
        /// Expired, already used, revoked, or never was.
        case stale
        /// Nobody is logged in: create an account or log in.
        case welcome
        /// The invited person is logged in.
        case join
        /// Someone else is logged in.
        case otherAccount
    }

    var kind: Kind
    var token = ""
    var organization = ""
    var inviter = ""
    /// The invited email.
    var email = ""
    var role: Membership.Role = .responder
    /// Who is logged in.
    var reader = ""

    /// The page of `token`'s invitation while its link works, as someone logged out sees it.
    static func load(token: String, _ conn: Connection) async throws -> InvitationView? {
        let repo = conn.repo()
        guard let invitation = try await OrganizationsContext(conn).invitation(token: token),
              let organization = try await repo.get(Organization.self, id: invitation.organizationId)
        else { return nil }
        let inviter = try await repo.get(User.self, id: invitation.invitedBy)?.email ?? "An admin"
        return InvitationView(
            kind: .welcome, token: token, organization: organization.name, inviter: inviter,
            email: invitation.email, role: invitation.role
        )
    }

    var title: String {
        kind == .stale ? "Invitation" : "Join \(organization)"
    }

    var isStale: Bool { kind == .stale }
    var isWelcome: Bool { kind == .welcome }
    var isJoin: Bool { kind == .join }
    var isOtherAccount: Bool { kind == .otherAccount }

    var invitedAs: String {
        "\(InvitationMail.article(role)) \(role.rawValue)"
    }

    var duty: String {
        InvitationMail.duty(role)
    }
}
