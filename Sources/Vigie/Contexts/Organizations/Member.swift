import Roost

struct Member: Sendable {
    let user: User
    let membership: Membership

    var role: Membership.Role {
        membership.role
    }

    var organizationId: UUID {
        membership.organizationId
    }

    func can(_ permission: Permission) -> Bool {
        role.can(permission)
    }

    static func current(_ conn: Connection) async throws -> Member {
        guard conn.currentUser(User.self) != nil else {
            throw NexusHTTPError(.unauthorized, message: "Sign in first")
        }

        guard let organizationId = conn.currentOrganizationID, let member = try await of(conn, in: organizationId) else {
            throw NexusHTTPError(.forbidden, message: "You're not a member of any organization")
        }
        return member
    }

    static func of(_ conn: Connection, in organizationId: UUID) async throws -> Member? {
        guard let user = conn.currentUser(User.self) else { return nil }
        return try await of(user, in: organizationId, repo: conn.repo())
    }

    static func of(_ user: User, in organizationId: UUID, repo: any Repo) async throws -> Member? {
        try await OrganizationsContext(repo: repo).activeMembership(of: user.id, in: organizationId).map {
            Member(user: user, membership: $0)
        }
    }
}
