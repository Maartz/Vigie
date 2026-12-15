import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// The mails `app` sent, once the one its controller sends after answering has gone out.
private func mails(of app: TestApp<Vigie>, count: Int) async throws -> [Email] {
    for _ in 0 ..< 100 where await app.mailbox.sentEmails.count < count {
        try await Task.sleep(for: .milliseconds(20))
    }
    return await app.mailbox.sentEmails
}

/// Logs `email` in from a fresh browser.
private func logIn(_ app: TestApp<Vigie>, _ email: String, _ password: String) async throws -> (TestBrowser<Vigie>, TestResponse) {
    let browser = app.browser()
    let page = try await browser.get("/auth/login")
    let response = try await browser.post("/auth/login", form: ["email": email, "password": password, "_csrf_token": csrf(page)])
    return (browser, response)
}

@Test("Signing up asks for a name, which the pages show instead of the email")
func signUpWithAName() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        let form = try await browser.get("/auth/register")
        #expect(form.text.contains(#"name="name""#))
        let fields = ["email": "rex@vigie.test", "password": "a-long-password", "organization": "Acme", "_csrf_token": try csrf(form)]

        let blank = try await browser.post("/auth/register", form: fields.merging(["name": "  "]) { $1 })
        #expect(blank.status == .unprocessableContent)
        #expect(blank.text.contains("Enter your name"))
        let long = try await browser.post("/auth/register", form: fields.merging(["name": String(repeating: "a", count: 81)]) { $1 })
        #expect(long.text.contains("Keep your name under 80 characters"))

        let created = try await browser.post("/auth/register", form: fields.merging(["name": "  Rex   Alvarez "]) { $1 })
        #expect(created.status.code == 303 || created.status.code == 302)
        let rex = try #require(try await repo.query(User.self).where { $0.email == "rex@vigie.test" }.first())
        #expect(rex.name == "Rex Alvarez")
        let page = try await browser.get("/monitors")
        #expect(page.text.contains(#"<span class="avatar-mark" aria-hidden="true">RA</span>"#))
        #expect(page.text.contains("<b>Rex Alvarez</b>"))
    }
}

@Test("The feed keeps the name its author had; who has the incident shows by name")
func namesInTheRoom() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        var rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, in: repo)
        let monitor = try await makeMonitor("Shop", for: ada, in: repo)
        let uptime = UptimeContext(repo: repo, mailer: TestDelivery(), jobs: nil)
        try await uptime.record("down", for: monitor)
        let monitorId = monitor.id
        let incident = try #require(try await repo.query(Incident.self).where { $0.monitorId == monitorId }.first())
        func context() async throws -> IncidentsContext {
            try await IncidentsContext(member: #require(Member.of(rex, in: acme.id, repo: repo)), repo: repo)
        }

        try await context().note(incident.id, "Before my name.")
        rex = try await AccountsContext(repo: repo).rename(rex, to: "Rex Alvarez")
        try await context().take(incident.id)

        let entries = try await IncidentLog.entries(of: incident.id, in: repo)
        #expect(entries.first { $0.kind == .note }?.authorDisplay == "rex@vigie.test")
        #expect(entries.last?.authorDisplay == "Rex Alvarez")
        #expect(entries.last?.authorInitials == "RA")

        let room = try await connect(IncidentLive(), at: "/incidents/\(incident.id)", as: ada, in: acme.id, repo: repo, parameters: ["id": incident.id.uuidString])
        let html = await room.html
        #expect(html.contains(#"<dd class="who-big"><span class="av" aria-hidden="true">RA</span><span><span class="addr" title="Rex Alvarez">Rex Alvarez"#))
        #expect(html.contains(#"<strong title="rex@vigie.test">Rex Alvarez</strong>"#))

        let rail = try await NowRail.load(for: #require(Member.of(ada, in: acme.id, repo: repo)), repo: repo)
        #expect(NowRailView(rail: rail, csrfTag: "").render().contains("<span>Rex</span>"))
    }
}

@Test("The account page changes the name, and the password given the current one, logging out the other sessions")
func accountPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        _ = try await AccountsContext(repo: repo).register(email: "rex@vigie.test", password: "a-long-password", organization: "Acme", name: "Rex")
        let (laptop, _) = try await logIn(app, "rex@vigie.test", "a-long-password")
        let (phone, _) = try await logIn(app, "rex@vigie.test", "a-long-password")

        let page = try await laptop.get("/account")
        #expect(page.status == .ok)
        #expect(page.text.contains("You log in as <strong>rex@vigie.test</strong>."))
        #expect(page.text.contains(#"value="Rex""#))

        let blank = try await laptop.post("/account/name", form: ["name": "", "_csrf_token": csrf(page)])
        #expect(blank.status == .unprocessableContent)
        #expect(blank.text.contains("Enter your name"))
        let renamed = try await laptop.post("/account/name", form: ["name": "Rex Alvarez", "_csrf_token": csrf(page)])
        #expect(renamed.header("Location") == "/account")
        #expect(try await repo.query(User.self).where { $0.email == "rex@vigie.test" }.first()?.name == "Rex Alvarez")

        let wrong = try await laptop.post("/account/password", form: ["current_password": "nope", "password": "another-long-one", "_csrf_token": csrf(page)])
        #expect(wrong.status == .unprocessableContent)
        #expect(wrong.text.contains("That&#39;s not your current password") || wrong.text.contains("That's not your current password"))
        let short = try await laptop.post("/account/password", form: ["current_password": "a-long-password", "password": "short", "_csrf_token": csrf(page)])
        #expect(short.text.contains("Password must be at least 8 characters"))

        let changed = try await laptop.post("/account/password", form: ["current_password": "a-long-password", "password": "another-long-one", "_csrf_token": csrf(page)])
        #expect(changed.header("Location") == "/account")
        #expect(try await laptop.get("/account").status == .ok)
        // The phone's session ended with the old password.
        #expect(try await phone.get("/account").status != .ok)
        #expect(try await logIn(app, "rex@vigie.test", "another-long-one").1.header("Location") == "/monitors")
        let mail = try #require(try await mails(of: app, count: 1).last)
        #expect(mail.to == "rex@vigie.test")
        #expect(mail.subject == "Your Vigie password changed")
    }
}

@Test("A forgotten password: the same answer for any email, a link that works once for an hour, and every session logged out")
func passwordReset() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let app = try await TestApp(Vigie.self, repository: repo)
        let accounts = AccountsContext(repo: repo)
        _ = try await accounts.register(email: "rex@vigie.test", password: "a-long-password", organization: "Acme", name: "Rex")
        let (session, _) = try await logIn(app, "rex@vigie.test", "a-long-password")
        #expect(try await app.browser().get("/auth/login").text.contains(#"<a href="/auth/reset">Forgot your password?</a>"#))

        let browser = app.browser()
        let form = try await browser.get("/auth/reset")
        let unknown = try await browser.post("/auth/reset", form: ["email": "nobody@vigie.test", "_csrf_token": csrf(form)])
        let known = try await browser.post("/auth/reset", form: ["email": " REX@vigie.test ", "_csrf_token": csrf(form)])
        // The same page, whoever asks: only the address they typed differs.
        #expect(unknown.status == .ok && known.status == .ok)
        #expect(unknown.text.replacingOccurrences(of: "nobody@vigie.test", with: "X")
            == known.text.replacingOccurrences(of: " REX@vigie.test ", with: "X"))
        #expect(known.text.contains("we sent it a link to choose a new password"))

        let mail = try #require(try await mails(of: app, count: 1).last)
        #expect(mail.to == "rex@vigie.test")
        #expect(await app.mailbox.sentEmails.count == 1)
        let token = String(try #require(mail.body.firstMatch(of: /\/auth\/reset\/([A-Za-z0-9_-]+)/)).1)
        // Kept hashed, as a session is.
        let stored = try await repo.query(UserToken.self).where { $0.context == "reset_password" }.all()
        #expect(stored.count == 1 && stored.first?.token != token)

        let page = try await browser.get("/auth/reset/\(token)")
        #expect(page.status == .ok)
        #expect(page.header("Referrer-Policy") == "no-referrer")
        let short = try await browser.post("/auth/reset/\(token)", form: ["password": "short", "_csrf_token": csrf(page)])
        #expect(short.status == .unprocessableContent)
        #expect(short.text.contains("Password must be at least 8 characters"))

        let done = try await browser.post("/auth/reset/\(token)", form: ["password": "a-new-long-password", "_csrf_token": csrf(page)])
        #expect(done.header("Location") == "/auth/login")
        // No automatic login, and every session ended.
        #expect(try await browser.get("/account").status != .ok)
        #expect(try await session.get("/account").status != .ok)
        #expect(try await logIn(app, "rex@vigie.test", "a-long-password").1.status == .unprocessableContent)
        #expect(try await logIn(app, "rex@vigie.test", "a-new-long-password").1.header("Location") == "/monitors")
        #expect(try await mails(of: app, count: 2).last?.subject == "Your Vigie password changed")

        // The link worked once.
        let used = try await browser.get("/auth/reset/\(token)")
        #expect(used.status == .notFound)
        #expect(used.text.contains("This link doesn't work anymore") || used.text.contains("This link doesn&#39;t work anymore"))

        // A newer link replaces the last; a link works for an hour.
        let first = try #require(try await accounts.requestReset(email: "rex@vigie.test")).token
        let second = try #require(try await accounts.requestReset(email: "rex@vigie.test")).token
        #expect(try await accounts.user(forReset: first) == nil)
        #expect(try await accounts.user(forReset: second) != nil)
        #expect(try await accounts.user(forReset: second, now: .now.addingTimeInterval(61 * 60)) == nil)
        #expect(try await accounts.requestReset(email: "nobody@vigie.test") == nil)
    }
}
