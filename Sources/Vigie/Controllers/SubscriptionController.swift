import Roost

/// The page a status-update email links to: it confirms the subscription, or ends it.
/// Opening the link changes nothing, since mail scanners open links too; the buttons do.
@Controller
struct SubscriptionController {
    func show() async throws -> Connection {
        guard let (subscription, organization) = try await StatusPage.subscription(token: token, repo: conn.repo()) else {
            return try conn.render(SubscriptionView(kind: .gone), title: "Status updates", status: .notFound)
        }
        let view = SubscriptionView(kind: subscription.isConfirmed ? .confirmed : .pending, token: token, organization: organization, email: subscription.email)
        return try conn.render(view, title: view.title)
    }

    func confirm() async throws -> Connection {
        guard try await StatusPage.confirm(token: token, repo: conn.repo()) != nil else {
            return try conn.render(SubscriptionView(kind: .gone), title: "Status updates", status: .notFound)
        }
        return conn.putFlash(.info, "Subscribed. You'll get an email each time there's an update.").redirect(to: "/subscriptions/\(token)")
    }

    func unsubscribe() async throws -> Connection {
        guard let organization = try await StatusPage.unsubscribe(token: token, repo: conn.repo()) else {
            return try conn.render(SubscriptionView(kind: .gone), title: "Status updates", status: .notFound)
        }
        let view = SubscriptionView(kind: .left, organization: organization)
        return try conn.render(view, title: view.title)
    }

    private var token: String {
        conn.params["token"] ?? ""
    }
}
