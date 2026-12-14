import Roost

/// Invitations to join an organization. Admins invite someone by email and revoke the
/// invitation; the invited person accepts it, signed in with that email. Every step is
/// audited, and the organization's open pages follow.
struct InvitationsContext: Sendable {
    let repo: any Repo
    let mailer: any MailDelivery

    init(repo: any Repo, mailer: any MailDelivery = Mailer.delivery) {
        self.repo = repo
        self.mailer = mailer
    }

    init(_ conn: Connection) {
        self.init(repo: conn.repo(), mailer: conn.mailer)
    }

    /// The organization's open invitations, expired ones included, newest first.
    func open(in organizationId: UUID) async throws -> [Invitation] {
        try await repo.query(Invitation.self)
            .where { $0.organizationId == organizationId && $0.acceptedAt.isNull() && $0.revokedAt.isNull() }
            .orderBy(\.createdAt, .desc)
            .all()
    }

    /// Invites `email` with `role`, and mails them the link. An open invitation to the same
    /// email is replaced, and its link stops working: inviting again resends. Returns the
    /// invitation and its token, which nothing but the mail keeps.
    @discardableResult
    func invite(email: String, role: Membership.Role, external: Bool, by member: Member) async throws -> (invitation: Invitation, token: String) {
        guard member.can(.manageMembers) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var errors = ValidationErrors()
        if !Self.looksLikeEmail(email) {
            errors.add(field: "email", "Enter a valid email address")
        }
        if role == .admin, external {
            errors.add("An admin is always internal")
        }
        guard errors.isValid else { throw errors }

        let token = Auth.generateToken()
        let organizationId = member.organizationId
        let inviter = member.user
        let mailer = mailer
        let invitation = try await repo.atomically { tx in
            // Two admins inviting the same email at once: the second waits, then replaces.
            guard let organization = try await tx.query(Organization.self).where({ $0.id == organizationId }).lock().first() else {
                throw NexusHTTPError(.notFound, message: "No organization here")
            }
            if let user = try await tx.query(User.self).where({ $0.email == email }).first(),
               let membership = try await tx.query(Membership.self)
                   .where({ $0.organizationId == organizationId && $0.userId == user.id }).first()
            {
                throw Self.problem("email", membership.isActive ? "Already a member" : "Reactivate this member instead")
            }
            let replaced = try await tx.query(Invitation.self)
                .where { $0.organizationId == organizationId && $0.email == email && $0.acceptedAt.isNull() && $0.revokedAt.isNull() }
                .all()
            for previous in replaced {
                _ = try await tx.update(Invitation.self, id: previous.id, Changes<Invitation>().setting(\.revokedAt, to: Date.now))
            }
            var invitation = Invitation()
            invitation.organizationId = organizationId
            invitation.email = email
            invitation.role = role
            invitation.external = external
            invitation.tokenHash = Auth.sha256Hex(token)
            invitation.invitedBy = inviter.id
            invitation.expiresAt = Date.now.addingTimeInterval(Invitation.lifetime)
            let created = try await tx.insert(invitation)
            var details = ["email": email, "role": role.rawValue]
            if external {
                details["external"] = "yes"
            }
            if !replaced.isEmpty {
                details["resent"] = "yes"
            }
            try await AuditLog.record(
                "member.invited", by: inviter, organization: organizationId,
                subject: ("invitation", created.id.uuidString), details: details, in: tx
            )
            // Last, so that a mail that can't leave cancels the invitation. A crash between
            // the mail and the commit leaves a link that leads nowhere; inviting again fixes it.
            do {
                try await mailer.deliver(InvitationMail(invitation: created, organization: organization, inviter: inviter, token: token).email)
            } catch {
                throw Self.refusal("Vigie couldn't send the email. Try again in a moment.")
            }
            return created
        }
        await OrganizationEvent.broadcast(organizationId)
        return (invitation, token)
    }

    /// The invitation of `token` while its link works: nil once it expired, was accepted or
    /// was revoked, as for a token that never existed.
    func pending(token: String) async throws -> Invitation? {
        let hash = Auth.sha256Hex(token)
        guard let invitation = try await repo.query(Invitation.self).where({ $0.tokenHash == hash }).first(),
              invitation.isPending()
        else { return nil }
        return invitation
    }

    /// `user` joins the organization of `token`'s invitation, with its role.
    @discardableResult
    func accept(token: String, as user: User) async throws -> Membership {
        let membership = try await repo.atomically { tx in try await Self.join(token: token, as: user, in: tx) }
        await MembersContext.announce(membership.organizationId, repo: repo)
        return membership
    }

    /// Accepts the invitation in `tx`, for a caller that runs its own transaction, such as
    /// registration. The caller announces the change once it commits.
    static func join(token: String, as user: User, in tx: any Repo) async throws -> Membership {
        let hash = Auth.sha256Hex(token)
        // Locked, so that a link opened twice makes one membership.
        guard let invitation = try await tx.query(Invitation.self).where({ $0.tokenHash == hash }).lock().first(),
              invitation.isPending()
        else {
            throw refusal("This invitation has expired or was already used")
        }
        guard invitation.email == user.email.lowercased() else {
            throw refusal("This invitation is for another email")
        }
        if let existing = try await tx.query(Membership.self)
            .where({ $0.organizationId == invitation.organizationId && $0.userId == user.id }).first()
        {
            throw refusal(existing.isActive
                ? "You're already a member of this organization"
                : "An admin deactivated your access here. Ask them to reactivate you.")
        }
        var membership = Membership()
        membership.organizationId = invitation.organizationId
        membership.userId = user.id
        membership.role = invitation.role
        membership.external = invitation.external
        membership.invitedBy = invitation.invitedBy
        let created = try await tx.insert(membership)
        _ = try await tx.update(Invitation.self, id: invitation.id, Changes<Invitation>().setting(\.acceptedAt, to: Date.now))
        var details = ["member": user.email, "role": invitation.role.rawValue]
        if invitation.external {
            details["external"] = "yes"
        }
        try await AuditLog.record(
            "invitation.accepted", by: user, organization: invitation.organizationId,
            subject: ("membership", created.id.uuidString), details: details, in: tx
        )
        return created
    }

    /// Revokes an open invitation of the member's organization: its link stops working.
    func revoke(_ id: UUID, by member: Member) async throws {
        guard member.can(.manageMembers) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        let organizationId = member.organizationId
        let actor = member.user
        try await repo.atomically { tx in
            guard let invitation = try await tx.query(Invitation.self)
                .where({ $0.id == id && $0.organizationId == organizationId }).lock().first(),
                invitation.isOpen
            else {
                throw NexusHTTPError(.notFound, message: "No open invitation here")
            }
            _ = try await tx.update(Invitation.self, id: id, Changes<Invitation>().setting(\.revokedAt, to: Date.now))
            try await AuditLog.record(
                "invitation.revoked", by: actor, organization: organizationId,
                subject: ("invitation", id.uuidString), details: ["email": invitation.email, "role": invitation.role.rawValue], in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    private static func looksLikeEmail(_ email: String) -> Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !email.contains(where: \.isWhitespace)
    }

    private static func problem(_ field: String, _ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(field: field, message)
        return errors
    }

    private static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
    }
}
