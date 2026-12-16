import Roost

@ESWTemplate("register.esw")
struct RegisterView {
    var email: String = ""
    var organization: String = ""
    var name: String = ""
    var error: String? = nil
    /// The token of the invitation being accepted, if any: the account joins its
    /// organization instead of starting one.
    var invitation: String? = nil
    /// The organization the invitation is for.
    var joining: String = ""
    /// Registration is closed to the uninvited: the page says so instead of its form.
    var inviteOnly = false

    /// The registration page of `token`'s invitation, the invited email filled in, or nil
    /// once the invitation no longer works.
    static func invited(_ token: String, _ conn: Connection, error: String? = nil) async throws -> RegisterView? {
        guard let invitation = try await InvitationView.load(token: token, conn) else { return nil }
        return RegisterView(email: invitation.email, error: error, invitation: token, joining: invitation.organization)
    }
}
