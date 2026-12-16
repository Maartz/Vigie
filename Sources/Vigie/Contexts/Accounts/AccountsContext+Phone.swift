import Foundation
import Roost

enum PhoneNumber {
    static func normalized(_ raw: String) -> String? {
        var number = raw.filter { !$0.isWhitespace && !".-()".contains($0) }
        if number.hasPrefix("00") {
            number = "+" + number.dropFirst(2)
        }

        return number.wholeMatch(of: /\+[1-9][0-9]{7,14}/) == nil ? nil : number
    }
}

/// The account's phone number: a code by text confirms it, and only a confirmed number
/// gets pages.
extension AccountsContext {
    static let phoneCodeLifetime: TimeInterval = 10 * 60
    static let phoneCodeAttempts = 5
    static let phoneCodesPerHour = 5

    /// Texts a code to `raw` from `organization`'s Twilio account: the organization the
    /// reader is in.
    func sendPhoneCode(to raw: String, for user: User, organization: UUID? = nil, now: Date = .now) async throws {
        guard let phone = PhoneNumber.normalized(raw) else {
            throw Self.problem("phone", "Write the number with its country code, like +1 1234 1234 12")
        }

        let userId = user.id

        if try await repo.query(User.self).where({ $0.phone == phone && $0.id != userId }).first() != nil {
            throw Self.problem("phone", "This number belongs to another account")
        }

        let sender: (any TextSender)? = if let organization {
            try await Texts.sender(for: organization, repo: repo)
        } else {
            Texts.outboxFallback ? OutboxTexts(repo: repo) : nil
        }
        guard let sender else {
            throw Self.problem("phone", "Your organization hasn't set up texts yet: ask an admin.")
        }

        let code = Self.newPhoneCode()
        try await repo.atomically { tx in
            if let earlier = try await tx.query(PhoneCode.self).where({ $0.userId == userId }).first() {
                try await tx.delete(PhoneCode.self, id: earlier.id)
            }
            var pending = PhoneCode()
            pending.userId = userId
            pending.phone = phone
            pending.hashedCode = Auth.sha256Hex(code)
            pending.expiresAt = now.addingTimeInterval(Self.phoneCodeLifetime)
            _ = try await tx.insert(pending)
        }

        try await sender.send(
            to: phone, body: "Vigie code: \(code). It confirms this number for on-call alerts. It expires in 10 minutes."
        )
    }

    @discardableResult
    func confirmPhone(_ code: String, for user: User, now: Date = .now) async throws -> User {
        let userId = user.id
        guard let pending = try await repo.query(PhoneCode.self).where({ $0.userId == userId }).first() else {
            throw Self.problem("code", "Ask for a code first")
        }
        if pending.expiresAt <= now {
            throw Self.problem("code", "That code has expired. Ask for a new one")
        }

        // The try is taken before the code is compared, in one statement: two guesses sent
        // at once can't both have the fifth try.
        let tries = try await repo.executeRawQuery("""
        UPDATE phone_codes SET attempts = attempts + 1
        WHERE id = \(pending.id) AND attempts < \(Self.phoneCodeAttempts)
        RETURNING id
        """)
        if tries.isEmpty {
            throw Self.problem("code", "Too many tries. Ask for a new code")
        }
        guard Auth.sha256Hex(code.filter { !$0.isWhitespace }) == pending.hashedCode else {
            throw Self.problem("code", "That code is wrong")
        }
        do {
            return try await repo.atomically { tx in
                let confirmed = try await tx.update(
                    User.self, id: userId,
                    Changes<User>().setting(\.phone, to: pending.phone).setting(\.phoneConfirmedAt, to: now)
                )
                try await tx.delete(PhoneCode.self, id: pending.id)
                return confirmed
            }
        } catch let error where isUniqueConstraintViolation(error) {
            // Another account confirmed the number since the code went out.
            throw Self.problem("code", "This number belongs to another account")
        }
    }

    func removePhone(for user: User) async throws {
        let userId = user.id
        try await repo.atomically { tx in
            _ = try await tx.update(User.self, id: userId, Changes<User>().setting(\.phone, to: nil).setting(\.phoneConfirmedAt, to: nil))
            if let pending = try await tx.query(PhoneCode.self).where({ $0.userId == userId }).first() {
                try await tx.delete(PhoneCode.self, id: pending.id)
            }
        }
    }

    func pendingPhoneCode(for user: User, now: Date = .now) async throws -> PhoneCode? {
        let userId = user.id
        return try await repo.query(PhoneCode.self).where { $0.userId == userId && $0.expiresAt > now }.first()
    }

    static func newPhoneCode() -> String {
        String(format: "%06d", Int.random(in: 0 ..< 1_000_000))
    }

    static func problem(_ field: String, _ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(field: field, message)
        return errors
    }
}
