import Roost

/// The email that carries an invitation's link.
struct InvitationMail {
    let invitation: Invitation
    let organization: Organization
    let inviter: User
    let token: String

    var link: String {
        let path = "/invitations/\(token)"
        return (try? Roost.url(path)) ?? path
    }

    var subject: String {
        "\(inviter.email) invited you to \(organization.name) on Vigie"
    }

    var body: String {
        """
        \(inviter.email) invited you to join \(organization.name) on Vigie, as \(InvitationMail.article(invitation.role)) \(invitation.role.rawValue).

        \(InvitationMail.duty(invitation.role))

        Accept the invitation:
        \(link)

        The link works once, until \(invitation.expiresAt.formatted(date: .long, time: .omitted)), and only for \(invitation.email). If you didn't expect this email, ignore it.
        """
    }

    var email: Email {
        Email(to: invitation.email, from: "Vigie <team@vigie.local>", subject: subject, body: body)
    }

    static func article(_ role: Membership.Role) -> String {
        role == .admin || role == .observer ? "an" : "a"
    }

    /// What the role does, in a sentence.
    static func duty(_ role: Membership.Role) -> String {
        switch role {
        case .admin: "Admins manage members and monitors, read the audit log, and step in on incidents nobody takes."
        case .responder: "Responders get incident and certificate alerts, manage monitors and handle incidents."
        case .observer: "Observers read monitors, incidents and the audit log, and change nothing."
        }
    }
}
