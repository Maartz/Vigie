import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// `Seeds/dev.sql`, the demo `roost db setup` loads, is plain SQL: this test keeps it in step
/// with the schema, and checks that its password works and that each page has something to show.
@Test("The demo seed loads once, logs ada in with its password, and fills every page")
func demoSeed() async throws {
    let seed = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Seeds/dev.sql")
    let sql = try String(contentsOf: seed, encoding: .utf8)
    try await withTestDatabase(Vigie.self) { repo in
        try await repo.executeRawSQL(sql)
        // A second run finds the demo and changes nothing.
        try await repo.executeRawSQL(sql)
        #expect(try await repo.query(Organization.self).all().count == 1)
        #expect(try await repo.query(Monitor.self).all().count == 15)

        let app = try await TestApp(Vigie.self, repository: repo)
        let ada = app.browser()
        let login = try await ada.get("/auth/login")
        let loggedIn = try await ada.post("/auth/login", form: [
            "email": "ada@acme.test", "password": "vigie-demo", "_csrf_token": csrf(login),
        ])
        #expect(loggedIn.header(.location) == "/monitors")

        let monitors = try await ada.get("/monitors")
        #expect(monitors.status == .ok)
        #expect(monitors.text.contains("Payments webhooks"))
        #expect(monitors.text.contains("1 not taken yet"))
        #expect(monitors.text.contains(#"class="why hold">In maintenance<span> until"#))
        #expect(monitors.text.contains("On call: "))
        #expect(monitors.text.contains("Paged Rex Alvarez"))

        // The rotation, its 14 days, both covers, and the texts.
        let onCall = try await ada.get("/organization/on-call")
        #expect(onCall.status == .ok)
        for name in ["Rex Alvarez", "Sam Whitfield", "Léa Fontaine", "Max Keller"] {
            #expect(onCall.text.contains(#"<span class="tl-name">\#(name)</span>"#))
        }
        #expect(onCall.text.contains("Sam Whitfield for Rex Alvarez"))
        #expect(onCall.text.contains("Léa Fontaine for Sam Whitfield"))
        #expect(try await ada.get("/dev/texts").text.contains("Payments webhooks is down (Connection refused). Reply 1 to take it."))

        let checkout = "f0000000-0000-4000-8000-000000000001"
        let room = try await ada.get("/incidents/\(checkout)")
        #expect(room.status == .ok)
        #expect(room.text.contains("A faulty deploy took down part of checkout."))
        // Rex was on call: Vigie mailed and texted him only.
        #expect(room.text.contains("2 alerts delivered"))

        let paymentsOutage = "f0000000-0000-4000-8000-000000000006"
        let postmortem = try await ada.get("/incidents/\(paymentsOutage)/postmortem")
        #expect(postmortem.status == .ok)
        #expect(postmortem.text.contains("Our payment provider had an outage in its EU region."))

        let status = try await ada.get("/status/a0000000-0000-4000-8000-000000000001")
        #expect(status.status == .ok)
        #expect(status.text.contains("Payments work normally again."))

        let month = try #require(try await ada.get("/reports").header(.location))
        let report = try await ada.get(month)
        #expect(report.status == .ok)
        #expect(report.text.contains("Checkout"))
        let audit = try await ada.get("/organization/audit")
        #expect(audit.status == .ok)
        #expect(audit.text.contains("Replaced by Payments webhooks"))
        #expect(audit.text.contains("Saved the on-call rotation"))
    }
}

@Test("The post-mortem folds a run of alert deliveries into one line that names each recipient")
func postmortemFoldsDeliveries() async throws {
    let seed = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Seeds/dev.sql")
    try await withTestDatabase(Vigie.self) { repo in
        try await repo.executeRawSQL(String(contentsOf: seed, encoding: .utf8))
        let app = try await TestApp(Vigie.self, repository: repo)
        let ada = app.browser()
        let login = try await ada.get("/auth/login")
        _ = try await ada.post("/auth/login", form: ["email": "ada@acme.test", "password": "vigie-demo", "_csrf_token": csrf(login)])

        let markdown = try await ada.get("/incidents/f0000000-0000-4000-8000-000000000006/postmortem.md").text
        #expect(markdown.contains("Vigie: 4 alerts delivered: mail to lea@acme.test, max@partner.test, rex@acme.test, sam@acme.test."))
        #expect(!markdown.contains("Mail delivered to lea@acme.test"))

        let audit = try await ada.get("/organization/audit").text
        #expect(audit.contains(#"<span class="action-name">Archived a monitor</span><code class="action-key">monitor.archived</code>"#))
    }
}
