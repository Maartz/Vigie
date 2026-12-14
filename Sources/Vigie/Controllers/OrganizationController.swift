import Roost

/// Starting an organization, and switching to another one the reader belongs to.
@Controller
struct OrganizationController {
    /// Creates the organization with the reader as its admin, and works in it right away.
    func create() async throws -> Connection {
        guard let user = conn.currentUser(User.self) else {
            throw NexusHTTPError(.unauthorized, message: "Sign in first")
        }
        do {
            let (organization, _) = try await OrganizationsContext(repo: conn.repo())
                .create(name: conn.bodyParams["name"] ?? "", admin: user)
            return conn.putSessionValue(OrganizationsContext.sessionKey, organization.id.uuidString)
                .putFlash(.info, "You're now working in \(organization.name)")
                .redirect(to: "/monitors")
        } catch let errors as ValidationErrors {
            let message = errors.fieldErrors.values.flatMap { $0 }.joined(separator: ". ")
            return conn.putFlash(.error, message).redirect(to: "/organization?new")
        }
    }

    /// Works in organization `:id`, if the reader is an active member; 404 otherwise.
    func select() async throws -> Connection {
        guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)),
              try await Member.of(conn, in: id) != nil
        else {
            throw NexusHTTPError(.notFound, message: "No organization here")
        }

        return conn.putSessionValue(OrganizationsContext.sessionKey, id.uuidString).redirect(to: "/monitors")
    }
}
