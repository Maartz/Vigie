import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("A monitor needs a name and an http(s) URL")
func monitorValidation() async throws {
    _ = try await Monitor.validate(FormValues(["name": "Site", "kind": "http", "url": "https://example.com"]).decode(Monitor.editable))
    let invalid = try FormValues(["name": "Site", "kind": "http", "url": "example.com"]).decode(Monitor.editable)
    await #expect(throws: ValidationErrors.self) { try await Monitor.validate(invalid) }

    // A blank URL gets one message, not "can't be blank" and the format's on top.
    let blank = try FormValues(["name": "Site", "kind": "http", "url": ""]).decode(Monitor.editable)
    let errors = await #expect(throws: ValidationErrors.self) { try await Monitor.validate(blank) }
    #expect(errors?["url"] == ["can't be blank"])
}

@Test("A webhook is optional, over https, or over http to this machine outside prod")
func webhookValidation() async throws {
    func monitor(webhook: String) throws -> Changes<Monitor> {
        try FormValues(["name": "Site", "kind": "http", "url": "https://example.com", "webhookUrl": webhook]).decode(Monitor.editable)
    }
    _ = try await Monitor.validate(monitor(webhook: ""))
    _ = try await Monitor.validate(monitor(webhook: "https://hooks.slack.com/services/T0/B0/x"))
    // Outside prod, http to this machine is allowed, for scripts/webhook-receiver.py.
    _ = try await Monitor.validate(monitor(webhook: "http://127.0.0.1:9999/hook"))
    await #expect(throws: ValidationErrors.self) { try await Monitor.validate(monitor(webhook: "http://hooks.slack.com/x")) }
}

@Test("A user never reaches another user's monitors")
func monitorsAreScopedToTheirOwner() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let bob = try await makeUser("bob@vigie.test", in: repo)
        let site = try await makeMonitor("site", for: ada, in: repo)
        let bobs = try await MonitorsContext(repo: repo, organizationId: organization(of: bob, in: repo))

        #expect(try await bobs.list().isEmpty)
        await #expect(throws: SpectroError.self) { try await bobs.get(site.id) }
        await #expect(throws: SpectroError.self) { try await bobs.delete(site.id) }
        #expect(try await MonitorsContext(repo: repo, organizationId: organization(of: ada, in: repo)).list().map(\.id) == [site.id])
    }
}

@Test("The public status page shows only its organization's monitors")
func publicStatusPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let bob = try await makeUser("bob@vigie.test", in: repo)
        _ = try await makeMonitor("ada-site", for: ada, in: repo)
        _ = try await makeMonitor("bob-site", for: bob, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)

        let page = try await app.get("/status/\(organization(of: ada, in: repo))")
        #expect(page.status.code == 200)
        #expect(page.text.contains("ada-site"))
        #expect(!page.text.contains("bob-site"))
        #expect(try await app.get("/status/nope").status.code == 404)
        await app.shutdown()
    }
}

@Test("The history holds each check of the user's own monitors")
func monitorHistory() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let bob = try await makeUser("bob@vigie.test", in: repo)
        let site = try await makeMonitor("site", for: ada, in: repo)
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("up", latency: 42, for: site)
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("down", for: site)
        try await UptimeContext(repo: repo, mailer: TestDelivery()).record("up", latency: 7, for: makeMonitor("other", for: bob, in: repo))

        let history = try await MonitorsContext(repo: repo, organizationId: organization(of: ada, in: repo)).history(since: .now.addingTimeInterval(-60))
        #expect(history.map(\.monitor.id) == [site.id])
        // One transaction, so NOW() gives both checks the same created_at: compare as a set.
        #expect(history[0].checks.map(\.status).sorted() == ["down", "up"])
        #expect(history[0].uptime == 50)
    }
}
