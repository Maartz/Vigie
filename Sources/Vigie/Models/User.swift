import Roost

@Schema("users")
struct User: Authenticatable {
    @ID var id: UUID
    @Column var email: String
    @Column var hashedPassword: String
    /// nil until they give one: pages show their email instead.
    @Column var name: String?
    @Timestamp var createdAt: Date

    @Column var phone: String?
    @Column var phoneConfirmedAt: Date?

    var authID: String {
        id.uuidString
    }
}

extension User {
    static let nameLimit = 80

    var person: Person {
        Person(id: id, name: name, email: email)
    }

    var displayName: String {
        person.displayName
    }
}

/// Someone as pages show them: by their name, or by their email when they gave none.
struct Person: Sendable, Equatable {
    let id: UUID
    let name: String?
    let email: String

    var displayName: String {
        name ?? email
    }

    /// "Rex", or "rex" for rex@acme.test: for a tight spot, such as a rail's ticket.
    var shortName: String {
        if let first = name?.split(separator: " ").first {
            return String(first)
        }
        return String(email.split(separator: "@").first ?? Substring(email))
    }

    var initials: String {
        name?.nameInitials ?? email.initials
    }
}

extension String {
    /// "Rex Alvarez" is RA, "Léa" L.
    var nameInitials: String {
        let letters = split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}
