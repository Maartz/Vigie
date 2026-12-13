import Roost
import RoostTest
import Testing
@testable import Vigie

private enum DeliveryFailure: Error { case unavailable }

private actor RecoveringMailer: MailDelivery {
    private(set) var attempts = 0
    private(set) var deliveries: [Email] = []

    func deliver(_ email: Email) throws {
        attempts += 1
        if attempts == 1 {
            throw DeliveryFailure.unavailable
        }
        deliveries.append(email)
    }
}

@Test("The next check or the periodic retry delivers a failed alert once", arguments: [false, true])
func retryMonitorMail(withoutCheck: Bool) async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("outbox-\(withoutCheck)@vigie.test", in: repo)
        var fixture = Monitor()
        fixture.name = "Backups"
        fixture.organizationId = try await organization(of: owner, in: repo)
        fixture.kind = "heartbeat"
        fixture.url = ""
        fixture.webhookUrl = "https://hooks.example.test/alerts"
        fixture.lastStatus = "up"
        let stale = try await repo.insert(fixture)
        let mailer = RecoveringMailer()
        let jobs = InMemoryJobQueue(runInline: false)

        await #expect(throws: (any Error).self) {
            try await UptimeContext(repo: repo, mailer: mailer, jobs: jobs).record("down", for: stale)
        }
        #expect(await mailer.attempts == 1)
        let stored = try await repo.getOrFail(Monitor.self, id: stale.id)
        #expect(stored.lastStatus == "down")
        #expect(try await repo.query(MonitorAlert.self).where { $0.monitorId == stale.id }.count() == 1)
        if withoutCheck {
            try await MonitorAlert.deliverPending(for: stored.id, repo: repo, mailer: mailer, jobs: jobs)
        } else {
            try await UptimeContext(repo: repo, mailer: mailer, jobs: jobs).record("down", for: stored)
        }
        try await UptimeContext(repo: repo, mailer: mailer, jobs: jobs).record("down", for: stale)
        try await MonitorAlert.deliverPending(for: stale.id, repo: repo, mailer: mailer, jobs: jobs)

        #expect(jobs.pending(SendWebhookJob.self).map(\.parameters.url) == ["https://hooks.example.test/alerts"])
        #expect(await mailer.attempts == 2)
        #expect(await mailer.deliveries.map(\.subject) == ["Backups is down"])
        #expect(try await repo.query(Incident.self).where { $0.monitorId == stale.id }.count() == 1)
        #expect(try await repo.query(Check.self).where { $0.monitorId == stale.id }.count() == (withoutCheck ? 2 : 3))
        #expect(try await repo.query(MonitorAlert.self).where { $0.monitorId == stale.id }.count() == 0)
    }
}
