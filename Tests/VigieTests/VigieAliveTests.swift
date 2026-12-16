import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("The heartbeat URL is called once the minute's checks went out, and not when they failed")
func heartbeatAfterChecks() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("owner@vigie.test", in: repo)
        _ = try await makeMonitor("site", for: owner, in: repo)
        let transport = RecordingTransport()
        let url = URL(string: "https://hc-ping.example/3f9a-secret")!

        try await Outbound.$transport.withValue(transport) {
            try await Heartbeat.$configured.withValue(url) {
                let jobs = InMemoryJobQueue(runInline: false)
                try await CheckAllMonitorsJob().execute(parameters: .init(), context: JobContext(repository: repo, queue: jobs, mailer: TestDelivery()))
                #expect(jobs.pending(CheckMonitorJob.self).count == 1)
                #expect(transport.requests.map(\.url) == [url])

                // A round that couldn't queue its checks says nothing.
                await #expect(throws: RefusingQueue.Refused.self) {
                    try await CheckAllMonitorsJob().execute(parameters: .init(), context: JobContext(repository: repo, queue: RefusingQueue(), mailer: TestDelivery()))
                }
                #expect(transport.requests.count == 1)
            }
            // Without a URL, nothing goes out.
            try await Heartbeat.$configured.withValue(nil) {
                try await CheckAllMonitorsJob().execute(parameters: .init(), context: JobContext(repository: repo, queue: InMemoryJobQueue(runInline: false), mailer: TestDelivery()))
            }
            #expect(transport.requests.count == 1)
        }
    }
}

@Test("A failing heartbeat stops nothing")
func heartbeatFailureIsQuiet() async throws {
    let transport = RecordingTransport { _ in throw URLError(.cannotConnectToHost) }
    await Outbound.$transport.withValue(transport) {
        await Heartbeat.beat(URL(string: "https://hc-ping.example/x"))
    }
    #expect(transport.requests.count == 1)
    #expect(Heartbeat.url(environment: ["VIGIE_HEARTBEAT_URL": "https://hc-ping.example/x"]) != nil)
    #expect(Heartbeat.url(environment: ["VIGIE_HEARTBEAT_URL": "ftp://x"]) == nil)
    #expect(Heartbeat.url(environment: [:]) == nil)
}

@Test("/health/checks says whether the checks still run")
func healthChecks() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let now = Date.now
        #expect(try await HealthController.checks(repo: repo, now: now) == (true, "ok: nothing to check"))

        let owner = try await makeUser("owner@vigie.test", in: repo)
        let site = try await makeMonitor("site", for: owner, in: repo)
        func checked(_ ago: TimeInterval) async throws {
            _ = try await repo.update(Monitor.self, id: site.id, Changes<Monitor>().setting(\.lastCheckedAt, to: now.addingTimeInterval(-ago)))
        }
        try await checked(34)
        #expect(try await HealthController.checks(repo: repo, now: now) == (true, "ok: last check 34 s ago"))

        try await checked(7 * 60)
        #expect(try await HealthController.checks(repo: repo, now: now) == (false, "stalled: last check 7 min ago"))

        let app = try await TestApp(Vigie.self, repository: repo)
        let page = try await app.browser().get("/health/checks")
        #expect(page.status == .serviceUnavailable)
        #expect(page.text.hasPrefix("stalled"))
        await app.shutdown()
    }
}
