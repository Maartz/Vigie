import Roost

/// A forgotten password, as the OWASP cheat sheet has it: the same answer whether an
/// account uses the email or not, a link that works once for an hour, every session logged
/// out once the password changes, no automatic login, and an email that says it changed.
struct PasswordResetController: Controller {
    enum Action: String, ControllerAction {
        case new, create, edit, update
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .new: new
        case .create: create
        case .edit: edit
        case .update: update
        }
    }

    static func new(_ conn: Connection) async throws -> Connection {
        try conn.render(PasswordResetView(), title: "Reset your password")
    }

    /// The mail goes out after the answer, so that the answer takes as long whether an
    /// account uses the email or not.
    static func create(_ conn: Connection) async throws -> Connection {
        let email = conn.bodyParams["email"] ?? ""
        if let (user, token) = try await AccountsContext(repo: conn.repo()).requestReset(email: email) {
            let mailer = conn.mailer
            let mail = PasswordMail.reset(for: user, token: token)
            Task { try? await mailer.deliver(mail) }
        }
        return try conn.render(PasswordResetView(email: email, sent: true), title: "Check your email")
    }

    static func edit(_ conn: Connection) async throws -> Connection {
        let token = conn.params["token"] ?? ""
        let works = try await AccountsContext(repo: conn.repo()).user(forReset: token) != nil
        return try respond(conn, NewPasswordView(token: token, works: works), status: works ? .ok : .notFound)
    }

    static func update(_ conn: Connection) async throws -> Connection {
        let token = conn.params["token"] ?? ""
        do {
            guard let user = try await AccountsContext(repo: conn.repo()).reset(token: token, password: conn.bodyParams["password"] ?? "") else {
                return try respond(conn, NewPasswordView(token: token, works: false), status: .notFound)
            }
            try? await conn.mailer.deliver(PasswordMail.changed(for: user))
            return conn.putFlash(.info, "Password changed. Log in with your new password.").redirect(to: "/auth/login")
        } catch let errors as ValidationErrors {
            let view = NewPasswordView(token: token, works: true, form: FormValues([:], errors: errors))
            return try respond(conn, view, status: .unprocessableContent)
        }
    }

    /// The token is in the address: no page it leads to learns it.
    private static func respond(_ conn: Connection, _ view: NewPasswordView, status: HTTPResponse.Status) throws -> Connection {
        try conn.putRespHeader("Referrer-Policy", "no-referrer").render(view, title: "Choose a new password", status: status)
    }
}
