import Roost

/// The fields the registration and login forms submit. Other fields are ignored.
struct Credentials: Codable, Sendable {
    let email: String
    let password: String
    let organization: String?
    let name: String?
}

struct AccountsContext: Sendable {
    let repo: any Repo
    static let sessionLifetime: TimeInterval = 24 * 60 * 60

    /// Creates the account and its organization, which the new user administers. The
    /// registration form always sends a name; without one, pages show the email.
    func register(email: String, password: String, organization: String, name: String? = nil) async throws -> (User, String) {
        guard try await registrationOpen() else {
            var refused = ValidationErrors()
            refused.add(Registration.inviteOnlyMessage)
            throw refused
        }
        let organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        var errors = ValidationErrors()
        if let problem = OrganizationsContext.nameProblem(organization) {
            errors.add(field: "organization", problem)
        }
        let (user, token, _) = try await create(email: email, password: password, name: name, errors: errors) { user, transaction in
            try await OrganizationsContext(repo: transaction).create(name: organization, admin: user)
        }
        return (user, token)
    }

    /// Creates the account of someone invited, who joins the invitation's organization
    /// instead of starting one.
    func register(email: String, password: String, invitation: String, name: String? = nil) async throws -> (User, String, Membership) {
        let result = try await create(email: email, password: password, name: name, errors: ValidationErrors()) { user, transaction in
            try await OrganizationsContext.join(token: invitation, as: user, in: transaction)
        }
        await OrganizationsContext.announce(result.2.organizationId, repo: repo)
        return result
    }

    /// Creates the user and a session token, then runs `then` in the same transaction.
    private func create<T: Sendable>(
        email: String, password: String, name: String?, errors: ValidationErrors,
        then: @escaping @Sendable (User, any Repo) async throws -> T
    ) async throws -> (User, String, T) {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = name.map(Self.trimmed)
        var errors = errors
        if let name, let problem = Self.nameProblem(name) {
            errors.add(field: "name", problem)
        }
        if email.isEmpty || !email.contains("@") {
            errors.add(field: "email", "Enter a valid email address")
        }
        if password.count < Auth.minimumPasswordLength {
            errors.add(field: "password", "Password must be at least 8 characters")
        }
        guard errors.isValid else { throw errors }
        if try await repo.query(User.self).where({ $0.email == email }).first() != nil {
            errors.add(field: "email", "Email is already taken")
            throw errors
        }
        let hash = try Auth.hashPassword(password)
        let token = Auth.generateToken()
        do {
            return try await repo.atomically { transaction in
                var user = User()
                user.email = email
                user.hashedPassword = hash
                user.name = name
                let created = try await transaction.insert(user)
                let outcome = try await then(created, transaction)
                try await Self.store(token: token, userId: created.id, in: transaction)
                return (created, token, outcome)
            }
        } catch {
            // The unique constraint also handles concurrent registrations.
            if isUniqueConstraintViolation(error) {
                var errors = ValidationErrors()
                errors.add(field: "email", "Email is already taken")
                throw errors
            }
            throw error
        }
    }

    func login(email: String, password: String) async throws -> (User, String)? {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let user = try await repo.query(User.self).where({ $0.email == email }).first(),
              Auth.verifyPassword(password, against: user.hashedPassword) else { return nil }
        let token = Auth.generateToken()
        try await Self.store(token: token, userId: user.id, in: repo)
        return (user, token)
    }

    func user(for token: String) async throws -> User? {
        let hash = Auth.sha256Hex(token)
        guard let match = try await repo.query(UserToken.self)
            .where({ $0.token == hash && $0.context == "session" }).first(),
            match.createdAt > Date().addingTimeInterval(-Self.sessionLifetime) else { return nil }
        return try await repo.get(User.self, id: match.userId)
    }

    func revoke(token: String) async throws {
        let hash = Auth.sha256Hex(token)
        if let match = try await repo.query(UserToken.self)
            .where({ $0.token == hash && $0.context == "session" }).first()
        {
            try await repo.delete(UserToken.self, id: match.id)
        }
    }

    // MARK: Forgotten passwords

    /// A reset link works for an hour, once.
    static let resetLifetime: TimeInterval = 60 * 60

    /// The token of a link that sets a new password for the account of `email`, or nil if
    /// no account uses it: whoever asks must not learn which. A new link replaces the last.
    /// The token is kept hashed, as a session's is.
    func requestReset(email: String) async throws -> (user: User, token: String)? {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty, let user = try await repo.query(User.self).where({ $0.email == email }).first() else { return nil }
        let token = Auth.generateToken()
        try await repo.atomically { tx in
            let userId = user.id
            for earlier in try await tx.query(UserToken.self).where({ $0.userId == userId && $0.context == "reset_password" }).all() {
                try await tx.delete(UserToken.self, id: earlier.id)
            }
            var record = UserToken()
            record.userId = user.id
            record.token = Auth.sha256Hex(token)
            record.context = "reset_password"
            record.sentTo = user.email
            _ = try await tx.insert(record)
        }
        return (user, token)
    }

    /// The account whose reset link this is, while it works: under an hour old, unused,
    /// and sent to the address the account still has.
    func user(forReset token: String, now: Date = .now) async throws -> User? {
        let hash = Auth.sha256Hex(token)
        guard let match = try await repo.query(UserToken.self).where({ $0.token == hash && $0.context == "reset_password" }).first(),
              match.createdAt > now.addingTimeInterval(-Self.resetLifetime),
              let user = try await repo.get(User.self, id: match.userId),
              match.sentTo == user.email
        else { return nil }
        return user
    }

    /// Sets the new password from a reset link. Every session ends, the link with them;
    /// the user logs in again. nil when the link no longer works.
    func reset(token: String, password: String) async throws -> User? {
        guard let user = try await user(forReset: token) else { return nil }
        if let problem = Self.passwordProblem(password) {
            var errors = ValidationErrors()
            errors.add(field: "password", problem)
            throw errors
        }
        try await setPassword(of: user.id, to: password)
        return user
    }

    // MARK: The account page

    /// Changes the name the user's teammates see. What they wrote before keeps the name
    /// they had then.
    func rename(_ user: User, to name: String) async throws -> User {
        let name = Self.trimmed(name)
        if let problem = Self.nameProblem(name) {
            var errors = ValidationErrors()
            errors.add(field: "name", problem)
            throw errors
        }
        return try await repo.update(User.self, id: user.id, Changes<User>().setting(\.name, to: name))
    }

    /// Changes the password, given the current one, and logs out every other session and
    /// any password reset link: whoever knew the old password is out.
    func changePassword(_ user: User, current: String, new: String, keeping session: String?) async throws {
        var errors = ValidationErrors()
        guard let stored = try await repo.get(User.self, id: user.id), Auth.verifyPassword(current, against: stored.hashedPassword) else {
            errors.add(field: "current_password", "That's not your current password")
            throw errors
        }
        if let problem = Self.passwordProblem(new) {
            errors.add(field: "password", problem)
            throw errors
        }
        try await setPassword(of: user.id, to: new, keeping: session)
    }

    /// Sets the password and deletes every token of the user but `session`: the other
    /// sessions end, and no reset link works anymore.
    func setPassword(of userId: UUID, to password: String, keeping session: String? = nil) async throws {
        let hash = try Auth.hashPassword(password)
        let kept = session.map(Auth.sha256Hex)
        try await repo.atomically { tx in
            _ = try await tx.update(User.self, id: userId, Changes<User>().setting(\.hashedPassword, to: hash))
            for token in try await tx.query(UserToken.self).where({ $0.userId == userId }).all() where token.token != kept {
                try await tx.delete(UserToken.self, id: token.id)
            }
        }
    }

    static func nameProblem(_ name: String) -> String? {
        if name.isEmpty { return "Enter your name" }
        if name.count > User.nameLimit { return "Keep your name under \(User.nameLimit) characters" }
        return nil
    }

    static func passwordProblem(_ password: String) -> String? {
        password.count < Auth.minimumPasswordLength ? "Password must be at least 8 characters" : nil
    }

    /// Spaces collapsed: "  Rex   Alvarez " is "Rex Alvarez".
    private static func trimmed(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func store(token: String, userId: UUID, in repo: any Repo) async throws {
        var record = UserToken()
        record.userId = userId
        record.token = Auth.sha256Hex(token)
        record.context = "session"
        _ = try await repo.insert(record)
    }
}
