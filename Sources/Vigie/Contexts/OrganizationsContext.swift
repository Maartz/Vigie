import Roost

struct OrganizationsContext {
    static let sessionKey = "organization_id"

    let repo: any Repo

    func create(name: String, admin: User) async throws -> (Organization, Membership) {
        var org = Organization()
        org.name = name

        let created_org = try await repo.insert(org)
        var membership = Membership()
        membership.organizationId = created_org.id
        membership.userId = admin.id
        membership.role = .admin
        return try await (created_org, repo.insert(membership))
    }

    func activeMembership(of userId: UUID, in organizationId: UUID) async throws -> Membership? {
        try await repo.query(Membership.self)
            .where { $0.userId == userId && $0.organizationId == organizationId && $0.deactivatedAt.isNull() }.first()
    }

    func organizations(of userId: UUID) async throws -> [Organization] {
        let memberships = try await repo.query(Membership.self)
            .where { $0.userId == userId && $0.deactivatedAt.isNull() }
            .orderBy(\.createdAt, .asc)
            .all()

        guard !memberships.isEmpty else { return [] }
        let organizations = try await repo.query(Organization.self)
            .where { $0.id.in(memberships.map(\.organizationId)) }
            .all()

        return memberships.compactMap { membership in organizations.first { $0.id == membership.organizationId }}
    }

    func responderEmails(of organizationId: UUID) async throws -> [String] {
        let responders = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.role == Membership.Role.responder && $0.deactivatedAt.isNull() }.all()

        guard !responders.isEmpty else { return [] }
        return try await repo.query(User.self)
            .where { $0.id.in(responders.map(\.userId)) }
            .orderBy(\.email, .asc).all().map(\.email)
    }
}

enum MemberOrganizationsKey: AssignKey {
    typealias Value = [Organization]
}

extension Connection {
    var currentOrganizationID: UUID? {
        (sessionValue(OrganizationsContext.sessionKey) as? String).flatMap(UUID.init(uuidString:))
    }

    var memberOrganizations: [Organization] {
        self[MemberOrganizationsKey.self] ?? []
    }
}
