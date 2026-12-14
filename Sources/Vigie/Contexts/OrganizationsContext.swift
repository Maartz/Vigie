import Roost

struct OrganizationsContext {
    static let sessionKey = "organization_id"

    let repo: any Repo

    /// Creates an organization with `admin` as its first admin, and records it.
    func create(name: String, admin: User) async throws -> (Organization, Membership) {
        let name = try Self.validName(name)
        return try await repo.atomically { tx in
            var organization = Organization()
            organization.name = name
            let created = try await tx.insert(organization)
            var membership = Membership()
            membership.organizationId = created.id
            membership.userId = admin.id
            membership.role = .admin
            let adminship = try await tx.insert(membership)
            try await AuditLog.record(
                "organization.created", by: admin, organization: created.id,
                subject: ("organization", created.id.uuidString), details: ["name": name], in: tx
            )
            return (created, adminship)
        }
    }

    /// Renames the organization; admins only.
    func rename(_ organizationId: UUID, to name: String, by member: Member) async throws -> Organization {
        guard member.organizationId == organizationId, member.can(.manageMembers) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        let name = try Self.validName(name)
        let renamed = try await repo.atomically { tx in
            guard let before = try await tx.get(Organization.self, id: organizationId) else {
                throw NexusHTTPError(.notFound, message: "No organization here")
            }
            guard before.name != name else { return before }
            let after = try await tx.update(Organization.self, id: organizationId, Changes<Organization>().setting(\.name, to: name))
            try await AuditLog.record(
                "organization.renamed", by: member.user, organization: organizationId,
                subject: ("organization", organizationId.uuidString), details: ["name": "\(before.name) → \(name)"], in: tx
            )
            return after
        }
        await OrganizationEvent.broadcast(organizationId)
        return renamed
    }

    /// What's wrong with an organization's name, trimmed, or nil.
    static func nameProblem(_ name: String) -> String? {
        if name.isEmpty { return "Enter your organization's name" }
        if name.count > 100 { return "Keep the name under 100 characters" }
        return nil
    }

    private static func validName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = nameProblem(name) {
            var errors = ValidationErrors()
            errors.add(field: "name", problem)
            throw errors
        }
        return name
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

    func adminEmails(of organizationId: UUID) async throws -> [String] {
        let admins = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.role == Membership.Role.admin && $0.deactivatedAt.isNull() }.all()

        guard !admins.isEmpty else { return [] }
        return try await repo.query(User.self)
            .where { $0.id.in(admins.map(\.userId)) }
            .orderBy(\.email, .asc).all().map(\.email)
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

enum CurrentRoleKey: AssignKey {
    typealias Value = Membership.Role
}

extension Connection {
    var currentRole: Membership.Role? {
        self[CurrentRoleKey.self]
    }

    var currentOrganizationID: UUID? {
        (sessionValue(OrganizationsContext.sessionKey) as? String).flatMap(UUID.init(uuidString:))
    }

    var memberOrganizations: [Organization] {
        self[MemberOrganizationsKey.self] ?? []
    }
}
