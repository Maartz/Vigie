import Roost

/// Something changed in an organization: its name, its members, or anything else its audit
/// log records. The organization's open pages read their data again.
enum OrganizationEvent: Codable, Sendable {
    case changed

    static func topic(_ organizationId: UUID) -> String {
        "organization:\(organizationId)"
    }

    static func broadcast(_ organizationId: UUID) async {
        await vigiePubSub.broadcast(OrganizationEvent.changed, to: topic(organizationId))
    }
}
