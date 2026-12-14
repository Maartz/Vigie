import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("A monitor mails its owner when its status changes, never on its first check")
func statusChangeMails() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let mailer = TestDelivery()
        let owner = try await makeUser("owner@vigie.test", in: repo)
        let monitors = try await monitors(of: owner, in: repo)
        let id = try await makeMonitor("site", for: owner, in: repo).id

        try await UptimeContext(repo: repo, mailer: mailer).record("up", latency: 42, for: monitors.get(id))
        #expect(await mailer.sentEmails.isEmpty)

        try await UptimeContext(repo: repo, mailer: mailer).record("down", for: monitors.get(id))
        #expect(await mailer.sentEmails.map(\.subject) == ["site is down"])
        #expect(await mailer.sentEmails.map(\.to) == ["owner@vigie.test"])

        try await UptimeContext(repo: repo, mailer: mailer).record("down", for: monitors.get(id))
        #expect(await mailer.sentEmails.count == 1)
    }
}

@Test("A monitor going down opens an incident, coming back up recovers it, and a relapse reopens it")
func incidents() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("owner@vigie.test", in: repo)
        let monitors = try await monitors(of: owner, in: repo)
        let id = try await makeMonitor("site", for: owner, in: repo).id
        func incidents() async throws -> [Incident] {
            try await repo.query(Incident.self).where { $0.monitorId == id }.orderBy(\.startedAt, .asc).all()
        }

        // Down from its very first check, and still down a minute later: one open incident.
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("down", for: monitors.get(id))
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("down", for: monitors.get(id))
        #expect(try await incidents().map { $0.endedAt == nil } == [true])

        // Back up: the incident recovers, and stays open for its cause.
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("up", latency: 42, for: monitors.get(id))
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("up", latency: 42, for: monitors.get(id))
        let recovered = try await incidents()
        #expect(recovered.map(\.isRecovered) == [true])
        #expect(recovered.first.flatMap { $0.endedAt.map { $0 >= recovered[0].startedAt } } == true)
        #expect(recovered.first?.isClosed == false)

        // Down again within the hour: the same incident reopens (IncidentFeedTests).
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("down", for: monitors.get(id))
        #expect(try await incidents().map(\.isRecovered) == [false])
    }
}

@Test("A webhook gets Discord's format on Discord's hosts, and Slack's anywhere else")
func webhookPayload() throws {
    func payload(_ url: String) throws -> [String: String] {
        try SendWebhookJob.payload("site is down", for: #require(URL(string: url)))
    }
    #expect(try payload("https://discord.com/api/webhooks/1/x") == ["content": "site is down"])
    #expect(try payload("https://canary.discord.com/api/webhooks/1/x") == ["content": "site is down"])
    #expect(try payload("https://discordapp.com/api/webhooks/1/x") == ["content": "site is down"])
    #expect(try payload("https://hooks.slack.com/services/T0/B0/x") == ["text": "site is down"])
    #expect(try payload("https://notdiscord.com/hook") == ["text": "site is down"])
}

@Test("The nightly purge drops the checks older than a week")
func pruneOldChecks() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("owner@vigie.test", in: repo)
        let site = try await makeMonitor("site", for: owner, in: repo)
        var old = Check()
        old.monitorId = site.id
        old.status = "up"
        old.createdAt = .now.addingTimeInterval(-8 * 86_400)
        _ = try await repo.insert(old)
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("up", latency: 42, for: site)

        try await PruneChecksJob.prune(repo)

        let left = try await repo.query(Check.self).where { $0.monitorId == site.id }.all()
        #expect(left.count == 1)
        #expect(left.allSatisfy { $0.createdAt > .now.addingTimeInterval(-60) })
    }
}
