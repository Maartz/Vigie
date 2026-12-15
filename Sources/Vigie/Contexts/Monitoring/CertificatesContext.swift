import Roost

/// Certificate expiry for https monitors: which certificates to read, what a read
/// changes, and when the owner hears about it.
struct CertificatesContext {
    static let readEvery: TimeInterval = 86400
    static let warningWindow: TimeInterval = 14 * 86400

    let repo: any Repo
    let mailer: any MailDelivery
    let jobs: (any RoostJobQueue)?

    init(repo: any Repo, mailer: any MailDelivery = Mailer.delivery, jobs: (any RoostJobQueue)? = nil) {
        self.repo = repo
        self.mailer = mailer
        self.jobs = jobs
    }

    init(_ context: JobContext) {
        self.init(repo: context.repo(), mailer: context.mailer, jobs: context.queue)
    }

    /// The https monitors whose certificate was never read, or not for a day.
    func due(at now: Date) async throws -> [Monitor] {
        let monitors = try await repo.query(Monitor.self).where { $0.kind == "http" && $0.archivedAt.isNull() }.all()
            .filter { $0.tlsEndpoint != nil }
        let reads = try await repo.query(MonitorCertificate.self).all()
        let lastRead = Dictionary(uniqueKeysWithValues: reads.map { ($0.monitorId, $0.checkedAt) })
        return monitors.filter { monitor in
            lastRead[monitor.id].map { now.timeIntervalSince($0) >= Self.readEvery } ?? true
        }
    }

    /// Keeps a read's result, `nil` when the read failed, and warns the owner when the
    /// certificate enters its last 14 days.
    func record(_ expiry: Date?, for monitor: Monitor, at now: Date = .now) async throws {
        let id = monitor.id
        let webhooks = jobs != nil
        try await repo.transaction { tx in
            // The monitor's lock keeps two reads of one monitor from both inserting.
            guard let current = try await tx.query(Monitor.self).where({ $0.id == id }).lock(.update).first(), !current.isArchived else { return }
            let stored = try await tx.query(MonitorCertificate.self).where { $0.monitorId == id }.first()
            let warn = expiry.map { Self.warns(expiry: $0, lastWarning: stored?.warnedAt, at: now) } ?? false

            if let stored {
                var changes = Changes<MonitorCertificate>().setting(\.checkedAt, to: now)
                // A failed read keeps the last expiry: the HTTP check already reports the site down.
                if let expiry {
                    changes = changes.setting(\.expiresAt, to: expiry)
                }
                if warn {
                    changes = changes.setting(\.warnedAt, to: now)
                }
                _ = try await tx.update(MonitorCertificate.self, id: stored.id, changes)
            } else {
                var certificate = MonitorCertificate()
                certificate.monitorId = id
                certificate.expiresAt = expiry
                certificate.checkedAt = now
                certificate.warnedAt = warn ? now : nil
                _ = try await tx.insert(certificate)
            }

            guard warn, let expiry else { return }
            let recipients = try await OrganizationsContext(repo: tx).responderEmails(of: current.organizationId)
            let phrase = Self.expiryPhrase(expiry, at: now)
            try await MonitorAlert.enqueue(
                for: current, recipients: recipients, webhooks: webhooks, in: tx,
                subject: "\(current.name)'s certificate \(phrase)",
                body: "The TLS certificate of \(current.url) \(phrase), on \(expiry.formatted(date: .long, time: .shortened)).\n\n\(Roost.url("/monitors/\(id)"))",
                webhookText: "\(current.name)'s certificate \(phrase): \(current.url)"
            )
        }
        await MonitorEvent.broadcast(for: monitor)
        try await MonitorAlert.deliverPending(for: id, repo: repo, mailer: mailer, jobs: jobs)
    }

    /// Whether a certificate expiring at `expiry` needs a warning: in its last 14 days and
    /// not warned about since they began. A renewed certificate gets its own warning.
    static func warns(expiry: Date, lastWarning: Date?, at now: Date) -> Bool {
        guard expiry.timeIntervalSince(now) <= warningWindow else { return false }
        return lastWarning.map { $0 < expiry.addingTimeInterval(-warningWindow) } ?? true
    }

    /// "expires in 12 days", "expires today" or "expired 3 days ago".
    static func expiryPhrase(_ expiry: Date, at now: Date) -> String {
        let seconds = expiry.timeIntervalSince(now)
        let days = Int(abs(seconds) / 86400)
        let count = days == 1 ? "1 day" : "\(days) days"
        if days == 0 {
            return seconds < 0 ? "expired today" : "expires today"
        }
        return seconds < 0 ? "expired \(count) ago" : "expires in \(count)"
    }
}

extension Monitor {
    /// The host and port whose certificate an https check reads; nil for http and heartbeats.
    var tlsEndpoint: (host: String, port: Int)? {
        guard !isHeartbeat, let parts = URLComponents(string: url), parts.scheme == "https", let host = parts.host else { return nil }
        return (host, parts.port ?? 443)
    }
}
