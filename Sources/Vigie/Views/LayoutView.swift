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

    /// The public status page, its subscriptions and the post-mortems read as paper.
    var theme: String {
        let path = conn.request.path ?? ""
        return path.hasPrefix("/status/") || path.hasPrefix("/subscriptions/") || path.hasSuffix("/postmortem") ? "light" : ""
    }
}
