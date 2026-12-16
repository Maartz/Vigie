import Roost

/// The Organizations domain's façade: organizations, their members, invitations and API
/// tokens, one file each. Creating an organization or joining one needs no member; what a
/// member does (the members, the tokens) reads `actor`.
struct OrganizationsContext: Sendable {
    static let sessionKey = "organization_id"

    let repo: any Repo
    /// Who acts; nil for registration, invitations' links and jobs.
    let member: Member?
    let mailer: any MailDelivery

    init(repo: any Repo, member: Member? = nil, mailer: any MailDelivery = Mailer.delivery) {
        self.repo = repo
        self.member = member
        self.mailer = mailer
    }

    init(member: Member, repo: any Repo, mailer: any MailDelivery = Mailer.delivery) {
        self.init(repo: repo, member: member, mailer: mailer)
    }

    init(_ conn: Connection, member: Member? = nil) {
        self.init(repo: conn.repo(), member: member, mailer: conn.mailer)
    }

    /// The member acting, for what only a member does.
    var actor: Member {
        get throws {
            guard let member else { throw NexusHTTPError(.forbidden, message: "Sign in to an organization first") }
            return member
        }
    }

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

    /// Sets how long an incident nobody takes waits before Vigie alerts the admins, or
    /// turns escalation off with nil; admins only. Incidents already waiting follow the new
    /// delay: `jobs` gets theirs.
    @discardableResult
    func setEscalation(
        _ organizationId: UUID, to minutes: Int?, by member: Member, jobs: (any RoostJobQueue)?
    ) async throws -> Organization {
        guard member.organizationId == organizationId, member.can(.manageMembers) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        if let minutes, !Organization.escalationChoices.contains(minutes) {
            var errors = ValidationErrors()
            errors.add(field: "minutes", "Choose one of the delays")
            throw errors
        }
        let (organization, changed) = try await repo.atomically { tx in
            guard let before = try await tx.query(Organization.self).where({ $0.id == organizationId }).lock(.update).first() else {
                throw NexusHTTPError(.notFound, message: "No organization here")
            }
            guard before.escalationMinutes != minutes else { return (before, false) }
            let after = try await tx.update(Organization.self, id: organizationId, Changes<Organization>().setting(\.escalationMinutes, to: minutes))
            try await AuditLog.record(
                "organization.escalation_changed", by: member.user, organization: organizationId,
                subject: ("organization", organizationId.uuidString),
                details: ["escalation": "\(Self.escalationName(before.escalationMinutes)) → \(Self.escalationName(minutes))"], in: tx
            )
            return (after, true)
        }
        guard changed else { return organization }
        await OrganizationEvent.broadcast(organizationId)
        if let jobs {
            try await Escalation.rearm(organization, jobs: jobs, repo: repo)
        }
        return organization
    }

    /// "15 min", or "Off".
    static func escalationName(_ minutes: Int?) -> String {
        minutes.map { "\($0) min" } ?? "Off"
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

    static func problem(_ field: String, _ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(field: field, message)
        return errors
    }

    /// A rule that refuses the change: the form shows it above its buttons.
    static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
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
        sessionValue(OrganizationsContext.sessionKey, as: UUID.self)
    }

    var memberOrganizations: [Organization] {
        self[MemberOrganizationsKey.self] ?? []
    }
}
