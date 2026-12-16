import Roost

/// The page an invitation's link opens, and joining from it. Anyone with the link reads
/// the page; joining needs the account of the invited email.
struct InvitationController: Controller {
    enum Action: String, ControllerAction {
        case show, accept
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .show: show
        case .accept: accept
        }
    }

    static func show(_ conn: Connection) async throws -> Connection {
        let token = conn.params["token"] ?? ""
        guard var view = try await InvitationView.load(token: token, conn) else {
            return try conn.render(InvitationView(kind: .stale), title: "Invitation", status: .notFound)
        }
        guard let user = conn.currentUser(User.self) else {
            // Logging in comes back to this page.
            return try conn.putSessionValue("auth_return_to", "/invitations/\(token)").render(view, title: view.title)
        }
        view.reader = user.email
        view.kind = user.email == view.email ? .join : .otherAccount
        return try conn.render(view, title: view.title)
    }

    static func accept(_ conn: Connection) async throws -> Connection {
        let token = conn.params["token"] ?? ""
        guard let user = conn.currentUser(User.self) else {
            throw NexusHTTPError(.unauthorized, message: "Log in first")
        }
        do {
            let membership = try await OrganizationsContext(conn).accept(token: token, as: user)
            return try await welcome(conn, to: membership)
        } catch let errors as ValidationErrors {
            return conn.putFlash(.error, errors.modelErrors.joined(separator: ". ")).redirect(to: "/invitations/\(token)")
        }
    }

    /// Sends a new member to their organization's monitors.
    static func welcome(_ conn: Connection, to membership: Membership) async throws -> Connection {
        let name = try await conn.repo().get(Organization.self, id: membership.organizationId)?.name ?? "your new organization"
        return conn.putSessionValue(OrganizationsContext.sessionKey, membership.organizationId.uuidString)
            .deleteSessionValue("auth_return_to")
            .putFlash(.info, "Welcome to \(name)")
            .redirect(to: "/monitors")
    }
}
