import Roost

/// Assigns the reader's organizations and their role in the current one, which the
/// session keeps: the first organization when the session has none, or one the reader
/// has left.
func fetchCurrentOrganization() -> Plug {
    { conn in
        guard let userId = conn.authenticatedUserID.flatMap(UUID.init(uuidString:)) else { return conn }

        let context = OrganizationsContext(repo: conn.repo())
        let organizations = try await context.organizations(of: userId)
        var conn = conn.assign(MemberOrganizationsKey.self, value: organizations)
        if !organizations.contains(where: { $0.id == conn.currentOrganizationID }) {
            guard let first = organizations.first else {
                return conn.deleteSessionValue(OrganizationsContext.sessionKey)
            }
            conn = conn.putSessionValue(OrganizationsContext.sessionKey, first.id.uuidString)
        }

        guard let current = conn.currentOrganizationID,
              let membership = try await context.activeMembership(of: userId, in: current) else { return conn }
        return conn.assign(CurrentRoleKey.self, value: membership.role)
    }
}
