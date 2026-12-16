import Foundation

/// The address Vigie's mails come from: `VIGIE_MAIL_FROM`, which the SMTP provider must
/// accept, such as an address on a domain it verified.
enum MailSender {
    static let address: String = {
        let set = ProcessInfo.processInfo.environment["VIGIE_MAIL_FROM"]?.trimmingCharacters(in: .whitespaces) ?? ""
        return set.isEmpty ? "alerts@vigie.local" : set
    }()

    /// "`name` <address>", without what would break the header.
    static func named(_ name: String) -> String {
        "\(name.filter { !"\"<>\r\n".contains($0) }) <\(address)>"
    }
}
