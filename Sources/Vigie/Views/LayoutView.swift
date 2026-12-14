import Roost

@ESWTemplate("layout.esw")
struct LayoutView {
    let conn: Connection
    let title: String
    let content: String

    var user: User? {
        conn.currentUser(User.self)
    }

    var organization: Organization? {
        conn.memberOrganizations.first { $0.id == conn.currentOrganizationID }
    }

    /// The user's other organizations, which the switcher offers.
    var otherOrganizations: [Organization] {
        conn.memberOrganizations.filter { $0.id != conn.currentOrganizationID }
    }

    /// Admins and observers read the audit log.
    var canViewAudit: Bool {
        conn.currentRole?.can(.viewAudit) == true
    }

    /// An incident's war room sits under Monitors.
    func current(_ prefix: String) -> String {
        var path = conn.request.path ?? ""
        if path.hasPrefix("/incidents") { path = "/monitors" + path }
        return path.hasPrefix(prefix) ? "page" : "false"
    }

    /// The public status page, its subscriptions and the post-mortems read as paper; the
    /// rest of the app follows the reader's system, light or dark.
    var theme: String {
        isPublic || path.hasSuffix("/postmortem") ? "light" : ""
    }

    /// What customers read: the status page and its subscriptions, without the app around them.
    var isPublic: Bool {
        path.hasPrefix("/status/") || path.hasPrefix("/subscriptions/")
    }

    /// The sidebar, for a signed-in reader anywhere but on the public pages.
    var showsApp: Bool {
        user != nil && !isPublic
    }

    /// The reader's role in the current organization, under their email.
    var role: String? {
        conn.currentRole.map { $0.rawValue.prefix(1).uppercased() + $0.rawValue.dropFirst() }
    }

    /// Up to two letters for a name or an email: "Acme Cloud" is AC, "ada.lovelace@…" AL.
    func initials(_ name: String) -> String {
        let words = name.split(separator: "@").first.map(String.init) ?? name
        let parts = words.split(whereSeparator: { " ._+-".contains($0) }).prefix(2)
        let letters = parts.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    private var path: String {
        conn.request.path ?? ""
    }
}
