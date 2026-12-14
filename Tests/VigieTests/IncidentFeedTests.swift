import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// A mail server that's down.
private struct FailingDelivery: MailDelivery {
    func deliver(_: Email) async throws {
        throw URLError(.cannotConnectToHost)
    }
}

/// Rex, a responder, watches Shop; `mailer` keeps the alerts sent to him.
private struct Watch {
    let rex: User
    let shop: Monitor
    let mailer = TestDelivery()
    let repo: any Repo

    init(_ repo: any Repo) async throws {
        self.repo = repo
        rex = try await makeUser("rex@vigie.test", in: repo)
        shop = try await makeMonitor("Shop", for: rex, in: repo)
    }

    func check(_ status: String) async throws {
        let current = try #require(try await repo.get(Monitor.self, id: shop.id))
        try await UptimeContext(repo: repo, mailer: mailer, jobs: nil).record(status, latency: status == "up" ? 30 : nil, for: current)
    }

    func incidents() async throws -> [Incident] {
        try await repo.query(Incident.self).where { $0.monitorId == shop.id }.orderBy(\.startedAt, .asc).all()
    }

    func feed(_ incident: Incident) async throws -> [String] {
        try await IncidentLog.entries(of: incident.id, in: repo).map { [$0.kind.rawValue, $0.body].compactMap { $0 }.joined(separator: ": ") }
    }
}

@Test("A failure opens an incident: Vigie signs the opening, then each alert once delivered")
func downOpensAnIncident() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let watch = try await Watch(repo)
        try await watch.check("up")
        try await watch.check("down")
        let incident = try #require(try await watch.incidents().first)
        #expect(!incident.isRecovered && !incident.isClosed)
        #expect(try await watch.feed(incident) == ["opened", "alert_delivered: Mail delivered to rex@vigie.test"])
        let entries = try await IncidentLog.entries(of: incident.id, in: repo)
        #expect(entries.allSatisfy { $0.byVigie && $0.authorEmail == "Vigie" && $0.authorRole == nil })

        // The alert links the war room.
        let mail = try #require(await watch.mailer.sentEmails.first)
        #expect(mail.body.contains("War room: "))
        #expect(mail.body.hasSuffix("/incidents/\(incident.id)"))

        try await watch.check("up")
        #expect(try await watch.feed(incident).suffix(2) == ["recovered", "alert_delivered: Mail delivered to rex@vigie.test"])
        #expect(try await watch.incidents().first?.isRecovered == true)
    }
}

@Test("A failure within the hour after recovering reopens the same incident")
func relapseWithinAnHourReopens() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let watch = try await Watch(repo)
        try await watch.check("up")
        try await watch.check("down")
        try await watch.check("up")
        try await watch.check("down")
        let incidents = try await watch.incidents()
        #expect(incidents.count == 1)
        #expect(incidents.first?.isRecovered == false)
        let kinds = try await IncidentLog.entries(of: incidents[0].id, in: repo).map(\.kind).filter { $0 != .alertDelivered }
        #expect(kinds == [.opened, .recovered, .downAgain])
        // Every transition still alerts: down, up, down.
        #expect(await watch.mailer.sentEmails.map(\.subject) == ["Shop is down", "Shop is up", "Shop is down"])
    }
}

@Test("A failure more than an hour after recovering opens another incident; the first waits for its cause")
func downAfterAnHourOpensAnother() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let watch = try await Watch(repo)
        try await watch.check("up")
        try await watch.check("down")
        try await watch.check("up")
        let first = try #require(try await watch.incidents().first)
        _ = try await repo.update(Incident.self, id: first.id, Changes<Incident>().setting(\.endedAt, to: Date.now.addingTimeInterval(-3601)))
        try await watch.check("down")
        let incidents = try await watch.incidents()
        #expect(incidents.count == 2)
        #expect(incidents[0].isRecovered && !incidents[0].isClosed)
        #expect(!incidents[1].isRecovered)
    }
}

@Test("An incident closed without recovery stays as it was when the site comes back")
func closedIncidentsStayClosed() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let watch = try await Watch(repo)
        try await watch.check("up")
        try await watch.check("down")
        let incident = try #require(try await watch.incidents().first)
        _ = try await repo.update(Incident.self, id: incident.id, Changes<Incident>().setting(\.closedAt, to: Date.now))
        let entries = try await IncidentLog.entries(of: incident.id, in: repo).count

        try await watch.check("up")
        #expect(try await watch.incidents().first?.isRecovered == false)
        #expect(try await IncidentLog.entries(of: incident.id, in: repo).count == entries)
        // Its next failure is a new incident, not a relapse of the closed one.
        try await watch.check("down")
        #expect(try await watch.incidents().count == 2)
    }
}

@Test("An alert that wasn't delivered never enters the feed")
func undeliveredAlertsStayOut() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let shop = try await makeMonitor("Shop", for: rex, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: FailingDelivery(), jobs: nil)
        try await uptime.record("up", latency: 30, for: shop)
        let up = try #require(try await repo.get(Monitor.self, id: shop.id))
        await #expect(throws: (any Error).self) { try await uptime.record("down", for: up) }

        let incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == shop.id }.first())
        #expect(try await IncidentLog.entries(of: incident.id, in: repo).map(\.kind) == [.opened])
        let queued = try await repo.query(MonitorAlert.self).where { $0.monitorId == shop.id }.all()
        #expect(queued.map(\.incidentId) == [incident.id])
    }
}

@Test("The feed is append-only: the database refuses to change or delete an entry")
func feedIsAppendOnly() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let watch = try await Watch(repo)
        try await watch.check("up")
        try await watch.check("down")
        for sql in [#"UPDATE "incident_entries" SET "body" = 'forged'"#, #"DELETE FROM "incident_entries""#, #"TRUNCATE "incident_entries""#] {
            // Each attempt runs in its own savepoint, so that a refusal doesn't end the test's transaction.
            let error = await #expect(throws: (any Error).self, "\(sql)") {
                try await repo.transaction { transaction in try await transaction.executeRawSQL(sql) }
            }
            #expect(String(reflecting: error).contains("incident_entries is append-only"), "\(sql)")
        }
        let incident = try #require(try await watch.incidents().first)
        #expect(try await IncidentLog.entries(of: incident.id, in: repo).count == 2)
    }
}
