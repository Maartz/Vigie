import Roost

/// The reader's own account: the name their teammates see, and their password.
struct AccountController: Controller {
    enum Action: String, ControllerAction {
        case show, rename, password, phone, confirmPhone, removePhone
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .show: show
        case .rename: rename
        case .password: password
        case .phone: phone
        case .confirmPhone: confirmPhone
        case .removePhone: removePhone
        }
    }

    static func show(_ conn: Connection) async throws -> Connection {
        let user = try reader(conn)
        return try await conn.render(page(conn, user), title: "Your account")
    }

    static func rename(_ conn: Connection) async throws -> Connection {
        let user = try reader(conn)
        let name = conn.bodyParams["name"] ?? ""
        do {
            _ = try await AccountsContext(repo: conn.repo()).rename(user, to: name)
            return conn.putFlash(.info, "Name saved").redirect(to: "/account")
        } catch let errors as ValidationErrors {
            var view = try await page(conn, user)
            view.nameForm = FormValues(["name": name], errors: errors)
            return try conn.render(view, title: "Your account", status: .unprocessableContent)
        }
    }

    /// Changes the password; the email that says so goes out after, and its failure
    /// changes nothing.
    static func password(_ conn: Connection) async throws -> Connection {
        let user = try reader(conn)
        do {
            try await AccountsContext(repo: conn.repo()).changePassword(
                user, current: conn.bodyParams["current_password"] ?? "", new: conn.bodyParams["password"] ?? "",
                keeping: conn.authSessionToken
            )
            try? await conn.mailer.deliver(PasswordMail.changed(for: user))
            return conn.putFlash(.info, "Password changed. Your other sessions are logged out.").redirect(to: "/account")
        } catch let errors as ValidationErrors {
            var view = try await page(conn, user)
            view.passwordForm = FormValues([:], errors: errors)
            return try conn.render(view, title: "Your account", status: .unprocessableContent)
        }
    }

    static func phone(_ conn: Connection) async throws -> Connection {
        let user = try reader(conn)
        let phone = conn.bodyParams["phone"] ?? ""
        do {
            let organization = try? await Member.current(conn).membership.organizationId
            try await AccountsContext(repo: conn.repo()).sendPhoneCode(to: phone, for: user, organization: organization)
            return conn.putFlash(.info, "Code sent").redirect(to: "/account#phone")
        } catch let errors as ValidationErrors {
            var view = try await page(conn, user)
            view.phoneForm = FormValues(["phone": phone], errors: errors)
            return try conn.render(view, title: "Your account", status: .unprocessableContent)
        }
    }

    static func confirmPhone(_ conn: Connection) async throws -> Connection {
        let user = try reader(conn)
        do {
            try await AccountsContext(repo: conn.repo()).confirmPhone(conn.bodyParams["code"] ?? "", for: user)
            return conn.putFlash(.info, "Number confirmed").redirect(to: "/account#phone")
        } catch let errors as ValidationErrors {
            // Even an expired code: the form that says so stays on the page.
            var view = try await page(conn, user, now: .distantPast)
            view.codeForm = FormValues([:], errors: errors)
            return try conn.render(view, title: "Your account", status: .unprocessableContent)
        }
    }

    static func removePhone(_ conn: Connection) async throws -> Connection {
        let user = try reader(conn)
        try await AccountsContext(repo: conn.repo()).removePhone(for: user)
        return conn.putFlash(.info, "Number removed").redirect(to: "/account#phone")
    }

    /// The account page as `user` left it: with the code on its way, until it expires at `now`.
    private static func page(_ conn: Connection, _ user: User, now: Date = .now) async throws -> AccountView {
        try AccountView(user: user, pending: await AccountsContext(repo: conn.repo()).pendingPhoneCode(for: user, now: now))
    }

    private static func reader(_ conn: Connection) throws -> User {
        guard let user = conn.currentUser(User.self) else { throw NexusHTTPError(.unauthorized, message: "Log in first") }
        return user
    }
}
