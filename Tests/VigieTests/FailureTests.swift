import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("A failed request says why in a few words")
func failureWords() {
    func failure(_ code: URLError.Code) -> String {
        CheckMonitorJob.failure(URLError(code))
    }
    #expect(failure(.timedOut) == "Timeout after 10 s")
    #expect(failure(.cannotFindHost) == "Host not found")
    #expect(failure(.dnsLookupFailed) == "Host not found")
    #expect(failure(.cannotConnectToHost) == "Connection refused")
    #expect(failure(.serverCertificateHasBadDate) == "Certificate rejected")
    #expect(failure(.secureConnectionFailed) == "TLS failed")
    #expect(failure(.httpTooManyRedirects) == "Too many redirects")
    #expect(failure(.cancelled) == "Request failed (-999)")
    #expect(CheckMonitorJob.failure(CancellationError()) == "Request failed")
}

@Test("A check of a closed port fails as refused; an empty URL as invalid")
func pingFailures() async {
    #expect(await CheckMonitorJob.ping("http://127.0.0.1:9") == .failed("Connection refused"))
    #expect(await CheckMonitorJob.ping("") == .failed("Invalid URL"))
}

@Test("A site that answered and fails once is checked again 20 s later before anything is recorded")
func failureWaitsForConfirmation() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let mailer = TestDelivery()
        let owner = try await makeUser("owner@vigie.test", in: repo)
        let site = try await makeMonitor("site", for: owner, in: repo)
        try await UptimeContext(repo: repo, mailer: mailer).record("up", latency: 42, for: site)
        let jobs = InMemoryJobQueue(runInline: false)
        let context = JobContext(repository: repo, queue: jobs, mailer: mailer)
        func current() async throws -> Monitor {
            try #require(try await repo.get(Monitor.self, id: site.id))
        }
        let id = site.id

        // Nothing answers on port 9: the first failure only queues a second check.
        try await CheckMonitorJob().execute(parameters: .init(monitorID: id), context: context)
        #expect(try await current().lastStatus == "up")
        #expect(try await repo.query(Check.self).where { $0.monitorId == id }.all().count == 1)
        #expect(await mailer.sentEmails.isEmpty)
        let confirmation = try #require(jobs.pending(CheckMonitorJob.self).first)
        #expect(confirmation.parameters.confirming == true)
        #expect(confirmation.options.delay == CheckMonitorJob.confirmation)

        // The second one fails too: now it's down, and says why.
        try await CheckMonitorJob().execute(parameters: confirmation.parameters, context: context)
        #expect(try await current().lastStatus == "down")
        #expect(try await current().lastFailure == "Connection refused")
        let check = try #require(try await repo.query(Check.self).where { $0.monitorId == id }.orderBy(\.createdAt, .desc).first())
        #expect(check.failure == "Connection refused")
        #expect(await mailer.sentEmails.map(\.subject) == ["site is down"])
        #expect(jobs.pending(CheckMonitorJob.self).count == 1)

        // Already down: the next failure needs no confirmation.
        try await CheckMonitorJob().execute(parameters: .init(monitorID: id), context: context)
        #expect(jobs.pending(CheckMonitorJob.self).count == 1)
        #expect(try await repo.query(Check.self).where { $0.monitorId == id }.all().count == 3)
    }
}

@Test("The alert and the incident say why the site is down; the recovery, how long it was")
func alertsSayWhyAndHowLong() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let mailer = TestDelivery()
        let owner = try await makeUser("owner@vigie.test", in: repo)
        let site = try await makeMonitor("site", for: owner, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: mailer)
        func current() async throws -> Monitor {
            try #require(try await repo.get(Monitor.self, id: site.id))
        }
        try await uptime.record("up", latency: 42, for: current())
        try await uptime.record("down", failure: "HTTP 503", for: current())

        let down = try #require(await mailer.sentEmails.last)
        #expect(down.body.hasPrefix("site (http://127.0.0.1:9) went from up to down.\nReason: HTTP 503.\n\nWar room: "))
        let id = site.id
        let incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == id }.first())
        let opened = try #require(try await IncidentLog.entries(of: incident.id, in: repo).first)
        #expect(opened.sentence(for: try await current()) == "site stopped answering: HTTP 503.")

        // It answers again seconds later: the feed is append-only, so the outage can't be
        // made longer here, and the shortest one says a minute.
        try await uptime.record("up", latency: 40, for: current())
        #expect(try await current().lastFailure == nil)
        let up = try #require(await mailer.sentEmails.last)
        #expect(up.subject == "site is up")
        #expect(up.body.hasPrefix("site (http://127.0.0.1:9) went from down to up.\nDown for 1 min.\n\nWar room: "))
    }
}
