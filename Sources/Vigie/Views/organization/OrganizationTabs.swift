// swiftformat: disable unusedArguments

import Roost

/// The organization's tabs, under its name: links, with the open one marked
/// `aria-current="page"`. The first three are one live page, which they patch; the audit
/// log is another, which they navigate to and from.
struct OrganizationTabs: ESWComponent {
    static func render(current: String, canManage: Bool = false, canViewAudit: Bool = false) -> ESWLiveRender {
        let onAudit = current == OrganizationTab.audit.rawValue
        let members = current == OrganizationTab.members.rawValue ? "page" : "false"
        let escalation = current == OrganizationTab.escalation.rawValue ? "page" : "false"
        let tokens = current == OrganizationTab.tokens.rawValue ? "page" : "false"
        let audit = onAudit ? "page" : "false"
        return #live("""
        <nav class="tabs" aria-label="Organization">
          <a :if={!onAudit} href="/organization" aria-current={members} esw-patch>Members</a>
          <a :if={onAudit} href="/organization" aria-current={members} esw-navigate>Members</a>
          <a :if={!onAudit} href="/organization/escalation" aria-current={escalation} esw-patch>Escalation</a>
          <a :if={onAudit} href="/organization/escalation" aria-current={escalation} esw-navigate>Escalation</a>
          <a :if={canManage && !onAudit} href="/organization/tokens" aria-current={tokens} esw-patch>API tokens</a>
          <a :if={canManage && onAudit} href="/organization/tokens" aria-current={tokens} esw-navigate>API tokens</a>
          <a :if={canViewAudit} href="/organization/audit" aria-current={audit} esw-navigate>Audit log</a>
        </nav>
        """)
    }
}

/// A tab of the organization, by its path.
enum OrganizationTab: String, Sendable {
    case members, escalation, tokens, audit

    var path: String {
        self == .members ? "/organization" : "/organization/\(rawValue)"
    }

    /// The tab of the organization page at `path`; the audit log is a page of its own.
    init(path: String) {
        self = switch path {
        case "/organization/escalation": .escalation
        case "/organization/tokens": .tokens
        default: .members
        }
    }
}
