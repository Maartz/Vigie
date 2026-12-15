import Roost

/// An organization's API tokens. Admins create and revoke them; each change goes to the
/// audit log. A request authenticates with `authenticate(_:)`.
struct ApiTokensContext: Sendable {
    static let nameLimit = 60
    /// Live tokens an organization can have at once.
    static let limit = 20
    /// How stale `last_used_at` may be: a script calling every second writes once a minute.
    static let usageGranularity: TimeInterval = 60

    let member: Member
    let repo: any Repo

    /// What an API request acts as: the token, and the admin it acts for.
    struct Client: Sendable {
        let token: ApiToken
        let member: Member

        var organizationId: UUID {
            token.organizationId
        }

        /// How the audit log names the request's author.
        var label: String {
            "API token “\(token.name)”"
        }
    }

    /// The live tokens, the newest first, with who created each.
    func list() async throws -> [(token: ApiToken, creator: String)] {
        try authorize()
        let organizationId = member.organizationId
        let tokens = try await repo.query(ApiToken.self)
            .where { $0.organizationId == organizationId && $0.revokedAt.isNull() }
            .orderBy(\.createdAt, .desc)
            .all()
        guard !tokens.isEmpty else { return [] }
        let users = try await repo.query(User.self).where { $0.id.in(tokens.map(\.createdBy)) }.all()
        return tokens.map { token in (token, users.first { $0.id == token.createdBy }?.email ?? "A former member") }
    }

    /// Creates a token, and returns it with its secret: nothing else ever shows the secret.
    func create(name: String, access: ApiToken.Access) async throws -> (token: ApiToken, secret: String) {
        try authorize()
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var errors = ValidationErrors()
        if name.isEmpty {
            errors.add(field: "name", "Name the token after what uses it")
        } else if name.count > Self.nameLimit {
            errors.add(field: "name", "Keep the name under 60 characters")
        }
        guard errors.isValid else { throw errors }

        let secret = "vig_" + Auth.generateToken()
        let organizationId = member.organizationId
        let user = member.user
        let token = try await repo.atomically { tx in
            // Locked: two admins creating at once both count the other's token.
            _ = try await tx.query(Organization.self).where { $0.id == organizationId }.lock(.update).first()
            let live = try await tx.query(ApiToken.self)
                .where { $0.organizationId == organizationId && $0.revokedAt.isNull() }
                .all().count
            guard live < Self.limit else { throw Self.refusal("An organization has 20 tokens at most: revoke one first") }
            var token = ApiToken()
            token.organizationId = organizationId
            token.name = name
            token.access = access
            token.tokenHash = Auth.sha256Hex(secret)
            token.prefix = String(secret.prefix(12))
            token.createdBy = user.id
            let saved = try await tx.insert(token)
            try await AuditLog.record(
                "api_token.created", by: user, organization: organizationId, subject: ("api_token", saved.id.uuidString),
                details: ["name": name, "access": access.rawValue, "token": saved.prefix + "…"], in: tx
            )
            return saved
        }
        await OrganizationEvent.broadcast(organizationId)
        return (token, secret)
    }

    /// Revokes a token: the next request that sends it gets a 401.
    func revoke(_ id: UUID, reason: String? = nil) async throws {
        try authorize()
        let organizationId = member.organizationId
        let user = member.user
        try await repo.atomically { tx in
            guard let token = try await tx.query(ApiToken.self)
                .where({ $0.id == id && $0.organizationId == organizationId }).lock(.update).first(),
                !token.isRevoked
            else {
                throw NexusHTTPError(.notFound, message: "No token here")
            }
            _ = try await tx.update(ApiToken.self, id: id, Changes<ApiToken>().setting(\.revokedAt, to: Date.now))
            try await AuditLog.record(
                "api_token.revoked", by: user, organization: organizationId, subject: ("api_token", id.uuidString),
                details: ["name": token.name, "token": token.prefix + "…"], in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    /// The client of `secret`: nil for a token that doesn't exist or was revoked, or whose
    /// admin is no longer one. Notes when it was used, a minute apart at most.
    static func authenticate(_ secret: String, now: Date = .now, repo: any Repo) async throws -> Client? {
        let hash = Auth.sha256Hex(secret)
        guard secret.hasPrefix("vig_"),
              let token = try await repo.query(ApiToken.self).where({ $0.tokenHash == hash }).first(),
              !token.isRevoked,
              let user = try await repo.get(User.self, id: token.createdBy),
              let member = try await Member.of(user, in: token.organizationId, repo: repo),
              member.can(.manageMembers)
        else { return nil }
        if (token.lastUsedAt ?? .distantPast) < now.addingTimeInterval(-usageGranularity) {
            _ = try await repo.update(ApiToken.self, id: token.id, Changes<ApiToken>().setting(\.lastUsedAt, to: now))
        }
        return Client(token: token, member: member)
    }

    private func authorize() throws {
        guard member.can(.manageMembers) else {
            throw NexusHTTPError(.forbidden, message: "Only admins manage API tokens")
        }
    }

    private static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
    }
}
