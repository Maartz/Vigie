import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("Without a provider, a text lands in the outbox")
func outboxKeepsTexts() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        try await Texts.sender(repo: repo).send(to: "+33612345678", body: "Hi")
        let texts = try await repo.query(TextMessage.self).all()
        #expect(texts.count == 1)
        #expect(texts.first?.direction == .outgoing)
        #expect(texts.first?.phone == "+33612345678")
        #expect(texts.first?.body == "Hi")
    }
}

@Test("A text is plain ASCII: accents go, typographic punctuation becomes ASCII, the rest a question mark")
func textsBecomeASCII() {
    #expect(Texts.ascii("Léa’s café — prod…") == "Lea's cafe - prod...")
    #expect(Texts.ascii("漢") == "?")
    #expect(Texts.ascii("Payments webhooks is down") == "Payments webhooks is down")
}

@Test("/dev/texts shows each number's texts, and a reply there comes in from that phone")
func devTextsPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let accounts = AccountsContext(repo: repo)
        let (ada, token) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        let empty = try await browser.get("/dev/texts")
        #expect(empty.status == .ok)
        #expect(empty.text.contains("No text yet"))

        try await Texts.sender(repo: repo).send(to: "+33612345678", body: "Vigie code: 123456.")
        let page = try await browser.get("/dev/texts")
        #expect(page.text.contains(#"id="to-33612345678""#))
        #expect(page.text.contains("Vigie code: 123456."))

        let reply = try await browser.post("/dev/texts/reply", form: ["phone": "+33612345678", "body": " 1 ", "_csrf_token": csrf(page)])
        #expect(reply.header("Location") == "/dev/texts#to-33612345678")
        let incoming = try await repo.query(TextMessage.self).where { $0.direction == TextMessage.Direction.incoming }.all()
        #expect(incoming.map(\.phone) == ["+33612345678"])
        #expect(incoming.map(\.body) == ["1"])
        #expect(try await browser.get("/dev/texts").text.contains(#"<li class="from-phone">"#))
        await app.shutdown()
    }
}

@Test("Production has no /dev/texts")
func noDevTextsInProduction() {
    // TestApp always runs as test, so this reads the routes themselves.
    let production = Roost.$environmentOverride.withValue(.prod) { appRoutes() }
    #expect(!production.contains { $0.path.hasPrefix("/dev/") })
    #expect(appRoutes().contains { $0.path == "/dev/texts" })
}
