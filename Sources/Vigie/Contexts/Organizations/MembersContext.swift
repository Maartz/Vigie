import Roost

/// An organization's members. Every active member reads the list. Admins change roles,
/// deactivate and reactivate members, always with a reason, and the organization keeps at
/// least one active admin. Each change is audited in its own transaction.
struct MembersContext {
    let member: Member
    let repo: any Repo

    var organizationId: UUID {
        member.organizationId
    }

    /// Everyone who has been a member: the active ones first, each group by when they joined.
    func list() async throws -> [Member] {
        let memberships = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId }
            .orderBy(\.createdAt, .asc)
            .all()
        guard !memberships.isEmpty else { return [] }
        let users = try await repo.query(User.self).where { $0.id.in(memberships.map(\.userId)) }.all()
        let members = memberships.compactMap { membership in
            users.first { $0.id == membership.userId }.map { Member(user: $0, membership: membership) }
        }
        return members.filter(\.membership.isActive) + members.filter { !$0.membership.isActive }
    }

    /// Whether someone receives the organization's alerts.
    func hasActiveResponder() async throws -> Bool {
        try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.role == Membership.Role.responder && $0.deactivatedAt.isNull() }
            .first() != nil
    }

    func changeRole(_ membershipId: UUID, to role: Membership.Role, external: Bool, reason: String) async throws {
        try await write("member.role_changed", membershipId, reason: reason) { target, tx in
            guard target.isActive else { throw Self.refusal("Reactivate this member first") }
            guard role != .admin || !external else { throw Self.refusal("An admin is always internal") }
            guard role != target.role || external != target.external else { throw Self.refusal("That's already their role") }
            if target.role == .admin, role != .admin {
                try await Self.keepAnAdmin(besides: target, in: tx)
            }
            _ = try await tx.update(
                Membership.self, id: target.id, Changes<Membership>().setting(\.role, to: role).setting(\.external, to: external)
            )
            var details = ["from": target.role.rawValue, "to": role.rawValue]
            if external != target.external {
                details["external"] = "\(target.external ? "yes" : "no") → \(external ? "yes" : "no")"
            }
            return details
        }
    }

    func deactivate(_ membershipId: UUID, reason: String) async throws {
        try await write("member.deactivated", membershipId, reason: reason) { target, tx in
            guard target.isActive else { throw Self.refusal("This member is already deactivated") }
            if target.role == .admin {
                try await Self.keepAnAdmin(besides: target, in: tx)
            }
            _ = try await tx.update(Membership.self, id: target.id, Changes<Membership>().setting(\.deactivatedAt, to: Date.now))
            return ["role": target.role.rawValue]
        }
    }

    func reactivate(_ membershipId: UUID, as role: Membership.Role, reason: String) async throws {
        try await write("member.reactivated", membershipId, reason: reason) { target, tx in
            guard !target.isActive else { throw Self.refusal("This member is already active") }
            guard role != .admin || !target.external else { throw Self.refusal("An admin is always internal") }
            _ = try await tx.update(
                Membership.self, id: target.id, Changes<Membership>().setting(\.deactivatedAt, to: nil).setting(\.role, to: role)
            )
            return ["role": role.rawValue]
        }
    }

    /// Changes one membership of the organization and records `action`, with the details
    /// `change` returns and the reason. The organization's row stays locked until the
    /// transaction ends, so two admins can't each remove the other, the last two.
    private func write(
        _ action: String, _ membershipId: UUID, reason: String,
        _ change: @escaping @Sendable (Membership, any Repo) async throws -> [String: String]
    ) async throws {
        guard member.can(.manageMembers) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else {
            var errors = ValidationErrors()
            errors.add(field: "reason", "Give a reason")
            throw errors
        }
        let organizationId = organizationId
        let actor = member.user
        try await repo.atomically { tx in
            _ = try await tx.query(Organization.self).where { $0.id == organizationId }.lock().first()
            guard let target = try await tx.query(Membership.self)
                .where({ $0.id == membershipId && $0.organizationId == organizationId }).first()
            else {
                throw NexusHTTPError(.notFound, message: "No member here")
            }
            var details = try await change(target, tx)
            details["member"] = try await tx.get(User.self, id: target.userId)?.email ?? ""
            try await AuditLog.record(
                action, by: actor, organization: organizationId,
                subject: ("membership", membershipId.uuidString), details: details, reason: reason, in: tx
            )
        }
        await Self.announce(organizationId, repo: repo)
    }

    private static func keepAnAdmin(besides target: Membership, in tx: any Repo) async throws {
        let admins = try await tx.query(Membership.self)
            .where { $0.organizationId == target.organizationId && $0.role == Membership.Role.admin && $0.deactivatedAt.isNull() }
            .all()
        guard admins.contains(where: { $0.id != target.id }) else {
            throw refusal("An organization keeps at least one active admin")
        }
    }

    /// A rule that refuses the change: the form shows it above its buttons.
    private static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
    }

    /// The organization's open pages check their reader's membership again, which may have
    /// just started, changed or ended: the organization's own pages, and its monitors' pages.
    static func announce(_ organizationId: UUID, repo: any Repo) async {
        await OrganizationEvent.broadcast(organizationId)
        await vigiePubSub.broadcast(MonitorEvent.checked, to: MonitorEvent.topic(organizationId))
        let monitors = (try? await repo.query(Monitor.self).where { $0.organizationId == organizationId }.all()) ?? []
        for monitor in monitors {
            await vigiePubSub.broadcast(MonitorEvent.checked, to: MonitorEvent.topic(monitor: monitor.id))
        }
    }
}
