import Roost

struct RegistrationController: Controller {
    enum Action: String, ControllerAction {
        case new, create
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .new: new
        case .create: create
        }
    }

    static func new(_ conn: Connection) async throws -> Connection {
        if let token = conn.queryParams["invitation"] {
            // An invitation that no longer works: its page says so.
            guard let view = try await RegisterView.invited(token, conn) else { return conn.redirect(to: "/invitations/\(token)") }
            return try conn.render(view, title: "Join \(view.joining)")
        }
        let inviteOnly = try await !AccountsContext(repo: conn.repo()).registrationOpen()
        return try conn.render(RegisterView(inviteOnly: inviteOnly), title: "Register")
    }

    static func create(_ conn: Connection) async throws -> Connection {
        if let token = conn.bodyParams["invitation"], !token.isEmpty {
            return try await join(conn, token: token)
        }
        let email = conn.bodyParams["email"] ?? ""
        let organization = conn.bodyParams["organization"] ?? ""
        let name = conn.bodyParams["name"] ?? ""
        do {
            let form = try conn.permit(Credentials.self)
            let (user, token) = try await AccountsContext(repo: conn.repo()).register(
                email: form.email, password: form.password, organization: organization, name: name
            )
            return conn.loginUser(user, token: token).putFlash(.info, "Account created").redirectAfterLogin()
        } catch let errors as ValidationErrors {
            let message = (errors.modelErrors + errors.fieldErrors.sorted { $0.key < $1.key }.flatMap { $0.value }).joined(separator: ". ")
            let inviteOnly = errors.modelErrors.contains(Registration.inviteOnlyMessage)
            return try conn.render(
                RegisterView(email: email, organization: organization, name: name, error: inviteOnly ? nil : message, inviteOnly: inviteOnly),
                title: "Register", status: inviteOnly ? .forbidden : .unprocessableContent
            )
        }
    }

    /// Registers someone invited: they join the invitation's organization.
    private static func join(_ conn: Connection, token: String) async throws -> Connection {
        do {
            let form = try conn.permit(Credentials.self)
            let (user, sessionToken, membership) = try await AccountsContext(repo: conn.repo()).register(
                email: form.email, password: form.password, invitation: token, name: conn.bodyParams["name"] ?? ""
            )
            return try await InvitationController.welcome(conn.loginUser(user, token: sessionToken), to: membership)
        } catch let errors as ValidationErrors {
            let message = (errors.fieldErrors.sorted { $0.key < $1.key }.flatMap { $0.value } + errors.modelErrors).joined(separator: ". ")
            guard var view = try await RegisterView.invited(token, conn, error: message) else {
                return conn.putFlash(.error, message).redirect(to: "/invitations/\(token)")
            }
            view.name = conn.bodyParams["name"] ?? ""
            return try conn.render(view, title: "Join \(view.joining)", status: .unprocessableContent)
        }
    }
}
