import Crypto
import Foundation
import Roost

/// Seals a secret kept in the database, such as a Twilio token, with AES-256-GCM under a key
/// derived from `ROOST_SECRET_KEY_BASE`. Each kind of secret derives its own key from a
/// label. Roost seals its session cookie the same way but offers no helper for this
/// (FRICTIONS #89).
enum Sealed {
    enum Failure: Error { case noKey }

    /// The key for `label`: from `ROOST_SECRET_KEY_BASE`, or, outside production when it
    /// isn't set, from a fixed development base, since dev data guards nothing.
    static func key(_ label: String, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> SymmetricKey {
        let base: String
        if let set = environment["ROOST_SECRET_KEY_BASE"], !set.isEmpty {
            base = set
        } else if Roost.env != .prod {
            base = "vigie-development-only-key-base-never-in-production"
        } else {
            throw Failure.noKey
        }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(base.utf8)), info: Data("vigie.\(label)".utf8), outputByteCount: 32
        )
    }

    static func seal(_ secret: String, label: String, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> String {
        let box = try AES.GCM.seal(Data(secret.utf8), using: key(label, environment: environment))
        return box.combined!.base64EncodedString()
    }

    /// The secret, or nil when it was sealed under another key or changed.
    static func open(_ sealed: String, label: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let data = Data(base64Encoded: sealed), let box = try? AES.GCM.SealedBox(combined: data),
              let key = try? key(label, environment: environment),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return String(decoding: plain, as: UTF8.self)
    }
}
