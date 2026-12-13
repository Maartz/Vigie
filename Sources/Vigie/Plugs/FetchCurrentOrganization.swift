import Roost

func fetchCurrentOrganization() -> Plug {
    { conn in
        guard let userId = conn.authenticatedUserID.flatMap(UUID.init(uuidString:)) else { return conn }

        let organizations = try await OrganizationsContext(repo: conn.repo()).organizations(of: userId)
        let conn = conn.assign(MemberOrganizationsKey.self, value: organizations)
        if let current = conn.currentOrganizationID, organizations.contains(where: { $0.id == current }) {
            return conn
        }

        guard let first = organizations.first else {
            return conn.deleteSessionValue(OrganizationsContext.sessionKey)
        }

        return conn.putSessionValue(OrganizationsContext.sessionKey, first.id.uuidString)
    }
}
