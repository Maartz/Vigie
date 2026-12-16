import Roost

/// Who can create an account with a new organization. The first account of an instance
/// always can; after it, only someone invited, unless `VIGIE_OPEN_REGISTRATION` is true.
/// Tests keep it open unless they say otherwise, since most register several accounts.
enum Registration {
    /// What a test asks for, over the environment.
    @TaskLocal static var openOverride: Bool?

    static let inviteOnlyMessage = "This Vigie is invite-only. Ask an admin for an invitation."

    /// Whether anyone may register, whatever accounts exist.
    static func isOpen(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if let openOverride { return openOverride }
        if let value = environment["VIGIE_OPEN_REGISTRATION"] {
            return ["1", "true", "yes"].contains(value.lowercased())
        }
        return Roost.env == .test
    }
}

extension AccountsContext {
    /// Whether someone uninvited may register now: registration is open, or this is the
    /// instance's first account.
    func registrationOpen() async throws -> Bool {
        if Registration.isOpen() { return true }
        return try await repo.query(User.self).first() == nil
    }
}
