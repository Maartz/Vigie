import Roost

@ESWTemplate("subscription.esw")
struct SubscriptionView {
    enum Kind {
        /// Unsubscribed already, or never was.
        case gone
        case pending
        case confirmed
        /// Just unsubscribed.
        case left
    }

    var kind: Kind
    var token = ""
    var organization: Organization? = nil
    var email = ""

    var name: String {
        organization?.name ?? ""
    }

    var title: String {
        organization.map { "\($0.name) status updates" } ?? "Status updates"
    }

    var statusPath: String {
        organization.map { "/status/\($0.id)" } ?? "/"
    }

    var isGone: Bool { kind == .gone }
    var isPending: Bool { kind == .pending }
    var isConfirmed: Bool { kind == .confirmed }
    var hasLeft: Bool { kind == .left }
}
