import Roost

func fetchCurrentOrganization() -> Plug {
    { conn in
        guard let userId = conn.authenticatedUserID.flatMap(UUID.init(uuidString:)) else { return conn }

        let organizations = OrganizationsContext(repo: conn.repo())
        if let current = conn.currentOrganizationID,
           try await organizations.activeMembership(of: userId, in: current) != nil
        {
            return conn
        }

        guard let membership = try await organizations.firstActiveMembership(of: userId) else {
            return conn.deleteSessionValue(OrganizationsContext.sessionKey)
        }

        return conn.putSessionValue(OrganizationsContext.sessionKey, membership.organizationId.uuidString)
    }
}
