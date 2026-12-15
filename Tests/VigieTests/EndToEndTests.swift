import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// The whole product, through real forms, sessions, redirects and the real cron job:
/// sign up, add a monitor, let the job find it down and send the alert, read the public
/// page, keep a stranger out, find there's no deleting, log out. Every page it visits must link only to
/// routes that exist. The jobs run on the test's repository, so everything rolls back.
@Test("A user signs up, watches a site go down, and a stranger can't touch it")
func endToEnd() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        do {
            try await journey(app, repo: repo, ada: "ada@vigie.test", bob: "bob@vigie.test")
        } catch {
            await app.shutdown()
            throw error
        }
        await app.shutdown()
    }
}

private func journey(_ app: TestApp<Vigie>, repo: any Repo, ada adaEmail: String, bob bobEmail: String) async throws {
    let ada = app.browser()

    // Logged out, the monitors page sends to the login form.
    #expect(try await ada.get("/monitors").header("Location") == "/auth/login")

    // Sign up: the session is opened and the app lands on the monitors page.
    let form = try await ada.get("/auth/register")
    #expect(try await app.unroutedLinks(in: form) == [])
    let signedUp = try await ada.post("/auth/register", form: [
        "name": "Test person", "email": adaEmail, "password": "a-long-password", "organization": "Acme", "_csrf_token": csrf(form),
    ])
    #expect(signedUp.header("Location") == "/monitors")
    let list = try await ada.get("/monitors")
    #expect(list.status.code == 200)
    #expect(try await app.unroutedLinks(in: list) == [])

    // Add a monitor through the HTML form. Nothing listens on port 9, so it will be down,
    // and its webhook will fail without leaving the machine.
    let new = try await ada.get("/monitors/new")
    let token = try csrf(new)
    let created = try await ada.post("/monitors", form: [
        "name": "Local site", "kind": "http", "url": "http://127.0.0.1:9", "webhookUrl": "https://127.0.0.1:9/hook",
        "_csrf_token": token,
    ])
    let location = try #require(created.header("Location"))
    #expect(location.hasPrefix("/monitors/"))
    let show = try await ada.get(location)
    #expect(show.text.contains("<title>Local site — Vigie</title>"))
    #expect(try await app.unroutedLinks(in: show) == [])

    // The edit page shares the new page's form; a blank URL comes back with its error.
    let edit = try await ada.get(location + "/edit")
    #expect(edit.text.contains(#"value="http://127.0.0.1:9""#))
    #expect(edit.text.contains(#"value="https://127.0.0.1:9/hook""#))
    #expect(try await app.unroutedLinks(in: edit) == [])
    let invalid = try await ada.post(location, form: [
        "_method": "PUT", "name": "Local site", "kind": "http", "url": "", "_csrf_token": csrf(edit),
    ])
    #expect(invalid.status.code == 422)
    #expect(invalid.text.contains("be blank"))

    // The cron entry runs as it would every minute: it queues a check, which pings for real.
    // A first check has nothing to compare with, so it sends no alert.
    try await app.jobs.triggerScheduled(CheckAllMonitorsJob.self)
    let id = try #require(UUID(uuidString: String(location.dropFirst("/monitors/".count))))
    #expect(try await repo.get(Monitor.self, id: id)?.lastStatus == "down")
    #expect(await app.mailbox.sentEmails.isEmpty)

    // Had the site been up, the next check alerts the organization's responders. Ada
    // registered it, so she's its admin: the alert goes to Rex, its responder, not to her.
    let owner = try #require(try await repo.query(User.self).where { $0.email == adaEmail }.all().first)
    let acme = try await repo.getOrFail(Organization.self, id: organization(of: owner, in: repo))
    #expect(acme.name == "Acme")
    try await addMember(makeUser("rex@vigie.test", in: repo), to: acme, role: .responder, in: repo)
    _ = try await repo.update(Monitor.self, id: id, Changes<Monitor>().setting(\.lastStatus, to: "up"))
    try await app.jobs.triggerScheduled(CheckAllMonitorsJob.self)
    #expect(await app.mailbox.sentEmails.map(\.subject) == ["Local site is down"])
    #expect(await app.mailbox.sentEmails.map(\.to) == ["rex@vigie.test"])
    // The webhook goes out too. Nothing answers on port 9, so the job retries, then gives up.
    #expect(app.jobs.discarded(SendWebhookJob.self).map(\.parameters.url) == ["https://127.0.0.1:9/hook"])
    #expect(app.jobs.failedAttempts(SendWebhookJob.self) == SendWebhookJob.retryStrategy.maxAttempts)
    #expect(try await repo.query(Check.self).where { $0.monitorId == id }.all().map(\.status) == ["down", "down"])

    // The incident is visible before the live connection loads the chart.
    let page = try await ada.get(location).text
    #expect(page.contains("Ongoing"))
    #expect(page.contains("Loading latency…"))
    #expect(page.contains(#"esw-hook="LatencyChart" data-points="""#))
    let detail = try await connect(
        MonitorLive(), at: location, as: owner, in: acme.id, repo: repo, parameters: ["id": id.uuidString]
    )
    let connected = await detail.html
    #expect(connected.contains(/data-points="\[\[\d+,null\]\]" data-since="\d+"/))
    #expect(connected.contains("No answer yet"))
    await detail.close()

    // Anyone can read the organization's public page, no account needed.
    let status = try await app.browser().get("/status/\(acme.id)")
    #expect(status.text.contains("Local site"))
    #expect(status.text.contains("0.0% uptime"))
    #expect(status.text.contains(#"<body class="light">"#))
    #expect(status.text.contains("Local site is down."))
    #expect(status.text.contains("Major outage"))
    #expect(try await app.unroutedLinks(in: status) == [])

    // Another user can neither read nor change Ada's monitor.
    let bob = app.browser()
    let bobForm = try await bob.get("/auth/register")
    _ = try await bob.post("/auth/register", form: [
        "name": "Test person", "email": bobEmail, "password": "another-password", "organization": "Bob's shop", "_csrf_token": csrf(bobForm),
    ])
    let bobToken = try csrf(await bob.get("/monitors/new"))
    #expect(try await bob.get(location).status.code == 404)
    let changed = try await bob.post(location, form: [
        "_method": "PUT", "name": "Mine", "kind": "http", "url": "https://bob.example", "_csrf_token": bobToken,
    ])
    #expect(changed.status.code == 404)

    // Nobody deletes a monitor, not even Ada: there's no such route. She archives it from
    // the live pages instead (ArchiveTests).
    let deleted = try await ada.post(location, form: ["_method": "DELETE", "_csrf_token": token])
    #expect(deleted.status.code == 404 || deleted.status.code == 405)
    #expect(try await ada.get(location).status.code == 200)
    #expect(try await !repo.query(Check.self).where { $0.monitorId == id }.all().isEmpty)

    // Logging out closes the session.
    let loggedOut = try await ada.post("/auth/logout", form: ["_method": "DELETE", "_csrf_token": token])
    #expect(loggedOut.header("Location") == "/auth/login")
    #expect(try await ada.get("/monitors").header("Location") == "/auth/login")
}
