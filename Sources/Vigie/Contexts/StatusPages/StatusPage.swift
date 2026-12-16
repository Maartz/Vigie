import Roost

/// An organization's public status page: its monitors, the incidents it told the outside
/// about, and the visitors who get its updates by email. Anyone reads it; it shows only
/// what responders published, never the war room's notes.
struct StatusPage: Sendable {
    /// How long a resolved incident stays on the page.
    static let pastDays = 14
    /// A pending subscription gets its link again only after this long.
    static let confirmCooldown: TimeInterval = 10 * 60

    /// An incident as the outside sees it: its monitor and its updates.
    struct PublicIncident: Sendable {
        let incident: Incident
        let monitor: Monitor
        /// The newest first.
        let updates: [StatusUpdate]

        /// Resolved once a responder says so, or once the incident closes.
        var isResolved: Bool {
            incident.isClosed || updates.first?.stage == .resolved
        }

        var stage: StatusUpdate.Stage {
            isResolved ? .resolved : updates.first?.stage ?? .investigating
        }

        /// When it was resolved, for the page's past incidents.
        var resolvedAt: Date? {
            guard isResolved else { return nil }
            return updates.first { $0.stage == .resolved }?.createdAt ?? incident.closedAt
        }
    }

    let organization: Organization
    let monitors: [MonitorHistory]
    /// The incidents still going, the newest first.
    let ongoing: [PublicIncident]
    /// Those resolved in the last 14 days, the latest first.
    let past: [PublicIncident]

    static func load(_ organizationId: UUID, now: Date = .now, repo: any Repo) async throws -> StatusPage {
        guard let organization = try await repo.get(Organization.self, id: organizationId) else {
            throw NexusHTTPError(.notFound, message: "No status page here")
        }
        // Only the monitors the team shows: the others are its own business.
        let history = try await MonitorsContext(repo: repo, organizationId: organizationId)
            .history(since: now.addingTimeInterval(-3600))
            .filter(\.monitor.isPublic)
        // Archived monitors too: their incidents stay on the page for a while.
        let monitors = try await repo.query(Monitor.self).where { $0.organizationId == organizationId }.all().filter(\.isPublic)
        let ids = monitors.map(\.id)
        guard !ids.isEmpty else { return StatusPage(organization: organization, monitors: history, ongoing: [], past: []) }

        let since = now.addingTimeInterval(-TimeInterval(pastDays * 24 * 3600))
        let open = try await repo.query(Incident.self).where { $0.monitorId.in(ids) && $0.closedAt.isNull() }.all()
        // Spectro compares no optional column, closedAt included: the query bounds the start
        // instead, three months back, and the resolved date filters below.
        let recent = since.addingTimeInterval(-90 * 24 * 3600)
        let closed = try await repo.query(Incident.self)
            .where { $0.monitorId.in(ids) && $0.closedAt.isNotNull() && $0.startedAt.after(recent) }
            .all()
        let incidents = open + closed
        guard !incidents.isEmpty else { return StatusPage(organization: organization, monitors: history, ongoing: [], past: []) }

        let updates = try await repo.query(StatusUpdate.self)
            .where { $0.incidentId.in(incidents.map(\.id)) }
            .orderBy({ $0.createdAt }, .desc)
            .all()
        let byIncident = Dictionary(grouping: updates) { $0.incidentId }
        var published: [PublicIncident] = []
        for incident in incidents {
            if let updates = byIncident[incident.id], let monitor = monitors.first(where: { $0.id == incident.monitorId }) {
                published.append(PublicIncident(incident: incident, monitor: monitor, updates: updates))
            }
        }
        let ongoing = published.filter { !$0.isResolved }.sorted { $0.incident.startedAt > $1.incident.startedAt }
        let past = published.compactMap { item in item.resolvedAt.map { (item, $0) } }
            .filter { $0.1 >= since }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        return StatusPage(organization: organization, monitors: history, ongoing: ongoing, past: past)
    }

    // MARK: - Subscriptions

    /// Asks for `email` to get the organization's updates. A new or pending subscription
    /// gets the link that confirms it, at most every 10 minutes. The page answers the same
    /// whatever the email's state, so it never tells who subscribed.
    static func subscribe(
        _ email: String, to organizationId: UUID, now: Date = .now, repo: any Repo, mailer: any MailDelivery
    ) async throws {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard OrganizationsContext.looksLikeEmail(email) else {
            var errors = ValidationErrors()
            errors.add(field: "email", "Enter a valid email address")
            throw errors
        }
        guard let organization = try await repo.get(Organization.self, id: organizationId) else {
            throw NexusHTTPError(.notFound, message: "No status page here")
        }
        let existing = try await repo.query(StatusSubscription.self)
            .where { $0.organizationId == organizationId && $0.email == email }
            .first()
        let subscription: StatusSubscription
        switch existing {
        case let existing? where existing.isConfirmed:
            return
        case let existing? where existing.createdAt > now.addingTimeInterval(-confirmCooldown):
            return
        case let existing?:
            subscription = try await repo.update(StatusSubscription.self, id: existing.id, Changes<StatusSubscription>().setting(\.createdAt, to: now))
        case nil:
            var new = StatusSubscription()
            new.organizationId = organizationId
            new.email = email
            new.token = Auth.generateToken()
            new.createdAt = now
            subscription = try await repo.insert(new)
        }
        try await mailer.deliver(Email(
            to: email, from: sender(organization), subject: "Confirm your subscription to \(organization.name)'s status",
            body: """
            Someone, probably you, asked for \(organization.name)'s status updates at this address.

            Confirm your subscription:
            \(link(subscription))

            If it wasn't you, ignore this email: Vigie sends nothing until you confirm.
            """
        ))
    }

    /// The subscription of `token`, with its organization; nil for a token that's gone.
    static func subscription(token: String, repo: any Repo) async throws -> (StatusSubscription, Organization)? {
        guard !token.isEmpty,
              let subscription = try await repo.query(StatusSubscription.self).where({ $0.token == token }).first(),
              let organization = try await repo.get(Organization.self, id: subscription.organizationId)
        else { return nil }
        return (subscription, organization)
    }

    @discardableResult
    static func confirm(token: String, now: Date = .now, repo: any Repo) async throws -> StatusSubscription? {
        guard let (subscription, _) = try await subscription(token: token, repo: repo) else { return nil }
        guard !subscription.isConfirmed else { return subscription }
        return try await repo.update(StatusSubscription.self, id: subscription.id, Changes<StatusSubscription>().setting(\.confirmedAt, to: now))
    }

    /// Ends the subscription, and forgets its email.
    @discardableResult
    static func unsubscribe(token: String, repo: any Repo) async throws -> Organization? {
        guard let (subscription, organization) = try await subscription(token: token, repo: repo) else { return nil }
        try await repo.delete(StatusSubscription.self, id: subscription.id)
        return organization
    }

    static func subscriberCount(of organizationId: UUID, repo: any Repo) async throws -> Int {
        try await repo.query(StatusSubscription.self)
            .where { $0.organizationId == organizationId && $0.confirmedAt.isNotNull() }
            .all().count
    }

    // MARK: - Mail

    /// Mails `update` to its organization's confirmed subscribers. With a queue, each mail
    /// is a job, so one that fails retries alone; without one, they go one after the other.
    static func notify(_ update: StatusUpdate, repo: any Repo, mailer: any MailDelivery, jobs: (any RoostJobQueue)?) async throws {
        guard let incident = try await repo.get(Incident.self, id: update.incidentId),
              let monitor = try await repo.get(Monitor.self, id: incident.monitorId)
        else { return }
        let organizationId = monitor.organizationId
        let subscribers = try await repo.query(StatusSubscription.self)
            .where { $0.organizationId == organizationId && $0.confirmedAt.isNotNull() }
            .all()
        var firstFailure: (any Error)?
        for subscriber in subscribers {
            do {
                if let jobs {
                    try await jobs.push(SendStatusMailJob.self, parameters: .init(updateId: update.id, subscriptionId: subscriber.id))
                } else {
                    try await mail(update, to: subscriber, repo: repo, mailer: mailer)
                }
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        if let firstFailure {
            throw firstFailure
        }
    }

    static func mail(_ update: StatusUpdate, to subscriber: StatusSubscription, repo: any Repo, mailer: any MailDelivery) async throws {
        guard let incident = try await repo.get(Incident.self, id: update.incidentId),
              let monitor = try await repo.get(Monitor.self, id: incident.monitorId),
              let organization = try await repo.get(Organization.self, id: monitor.organizationId)
        else { return }
        let page = (try? Roost.url("/status/\(organization.id)")) ?? "/status/\(organization.id)"
        try await mailer.deliver(Email(
            to: subscriber.email, from: sender(organization), subject: "[\(organization.name)] \(update.stage.name): \(monitor.publicTitle)",
            body: """
            \(update.message)

            \(update.stage.name), \(UTC.minute(update.createdAt)) UTC. Status page: \(page)

            You get this because you subscribed to \(organization.name)'s status. Stop these emails:
            \(link(subscriber))
            """
        ))
    }

    /// "Acme status <status@vigie.local>", without what would break the header.
    private static func sender(_ organization: Organization) -> String {
        let name = organization.name.filter { !"\"<>\r\n".contains($0) }
        return "\(name) status <status@vigie.local>"
    }

    private static func link(_ subscription: StatusSubscription) -> String {
        let path = "/subscriptions/\(subscription.token)"
        return (try? Roost.url(path)) ?? path
    }
}
