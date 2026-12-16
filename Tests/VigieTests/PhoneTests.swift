import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// The code in the last text Vigie sent to `phone`.
private func lastCode(to phone: String, in repo: any Repo) async throws -> String {
    let text = try #require(try await repo.query(TextMessage.self).where { $0.phone == phone }.orderBy(\.createdAt, .desc).first())
    let match = try #require(text.body.firstMatch(of: /Vigie code: ([0-9]{6})\./))
    return String(match.1)
}

/// What `attempt` refused, field by field.
private func refusal(_ attempt: () async throws -> Void) async -> [String: [String]] {
    do {
        try await attempt()
        return [:]
    } catch let errors as ValidationErrors {
        return errors.fieldErrors
    } catch {
        return ["": ["\(error)"]]
    }
}

@Test("A number is kept in E.164: separators go, a leading 00 becomes +, and it needs its country code")
func phoneNumbersNormalize() {
    #expect(PhoneNumber.normalized("+33 6 12 34 56 78") == "+33612345678")
    #expect(PhoneNumber.normalized("0033 6.12.34.56.78") == "+33612345678")
    #expect(PhoneNumber.normalized("+1 (415) 555-0100") == "+14155550100")
    #expect(PhoneNumber.normalized("06 12 34 56 78") == nil)
    #expect(PhoneNumber.normalized("+0612345678") == nil)
    #expect(PhoneNumber.normalized("+33 6 12") == nil)
}

@Test("The code texted to a number confirms it; only then does the account keep the number")
func phoneConfirmedByCode() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let phones = AccountsContext(repo: repo)
        try await phones.sendPhoneCode(to: "+33 6 12 34 56 78", for: rex)

        let text = try #require(try await repo.query(TextMessage.self).first())
        #expect(text.direction == .outgoing)
        #expect(text.phone == "+33612345678")
        #expect(text.body.hasSuffix(". It confirms this number for on-call alerts. It expires in 10 minutes."))
        let code = try await lastCode(to: "+33612345678", in: repo)
        let pending = try #require(try await repo.query(PhoneCode.self).first())
        #expect(pending.hashedCode == Auth.sha256Hex(code))
        #expect(try await repo.get(User.self, id: rex.id)?.phone == nil)

        let confirmed = try await phones.confirmPhone(" \(code) ", for: rex)
        #expect(confirmed.phone == "+33612345678")
        #expect(confirmed.phoneConfirmedAt != nil)
        #expect(try await repo.query(PhoneCode.self).all().isEmpty)

        try await phones.removePhone(for: confirmed)
        let removed = try #require(try await repo.get(User.self, id: rex.id))
        #expect(removed.phone == nil)
        #expect(removed.phoneConfirmedAt == nil)
    }
}

@Test("A wrong code uses one of five tries, after which even the right one fails; a code expires after 10 minutes")
func phoneCodeRefusals() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let phones = AccountsContext(repo: repo)
        let now = Date()
        #expect(await refusal { try await phones.sendPhoneCode(to: "06 12 34 56 78", for: rex) }
            == ["phone": ["Write the number with its country code, like +1 1234 1234 12"]])
        #expect(await refusal { try await phones.confirmPhone("123456", for: rex) } == ["code": ["Ask for a code first"]])

        try await phones.sendPhoneCode(to: "+33612345678", for: rex, now: now)
        let code = try await lastCode(to: "+33612345678", in: repo)
        let wrong = code == "000000" ? "111111" : "000000"
        for _ in 1 ... 5 {
            #expect(await refusal { try await phones.confirmPhone(wrong, for: rex, now: now) } == ["code": ["That code is wrong"]])
        }
        #expect(await refusal { try await phones.confirmPhone(code, for: rex, now: now) } == ["code": ["Too many tries. Ask for a new code"]])

        try await phones.sendPhoneCode(to: "+33612345678", for: rex, now: now)
        let fresh = try await lastCode(to: "+33612345678", in: repo)
        #expect(await refusal { try await phones.confirmPhone(fresh, for: rex, now: now.addingTimeInterval(11 * 60)) }
            == ["code": ["That code has expired. Ask for a new one"]])
        #expect(try await repo.get(User.self, id: rex.id)?.phone == nil)
    }
}

@Test("A new code replaces the last: only the second one works")
func newCodeReplacesOld() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let phones = AccountsContext(repo: repo)
        try await phones.sendPhoneCode(to: "+33612345678", for: rex)
        let first = try await lastCode(to: "+33612345678", in: repo)
        try await phones.sendPhoneCode(to: "+33698765432", for: rex)
        let second = try await lastCode(to: "+33698765432", in: repo)
        #expect(try await repo.query(PhoneCode.self).all().count == 1)

        if first != second {
            #expect(await refusal { try await phones.confirmPhone(first, for: rex) } == ["code": ["That code is wrong"]])
        }
        #expect(try await phones.confirmPhone(second, for: rex).phone == "+33698765432")
    }
}

@Test("A number belongs to one account")
func phoneBelongsToOneAccount() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let phones = AccountsContext(repo: repo)
        try await phones.sendPhoneCode(to: "+33612345678", for: ada)
        try await phones.confirmPhone(lastCode(to: "+33612345678", in: repo), for: ada)

        #expect(await refusal { try await phones.sendPhoneCode(to: "0033 6 12 34 56 78", for: rex) }
            == ["phone": ["This number belongs to another account"]])
        // Ada's own number, again: a new code, no refusal.
        try await phones.sendPhoneCode(to: "+33612345678", for: ada)
    }
}

@Test("/account: give a number, confirm it with the texted code, see it, remove it")
func accountPagePhone() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (rex, token) = try await AccountsContext(repo: repo).register(email: "rex@vigie.test", password: "a-long-password", organization: "Acme", name: "Rex")
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(rex, token: token)

        let page = try await browser.get("/account")
        #expect(page.text.contains("Phone for on-call"))
        #expect(page.text.contains(#"type="tel""#))
        #expect(page.text.contains("Text me a code"))

        let refused = try await browser.post("/account/phone", form: ["phone": "06 12 34 56 78", "_csrf_token": csrf(page)])
        #expect(refused.status == .unprocessableContent)
        #expect(refused.text.contains("Write the number with its country code, like +1 1234 1234 12"))

        let sent = try await browser.post("/account/phone", form: ["phone": "+33 6 12 34 56 78", "_csrf_token": csrf(page)])
        #expect(sent.header("Location") == "/account#phone")
        let pending = try await browser.get("/account")
        #expect(pending.text.contains(#"Enter the code we texted to <strong class="mono">+33612345678</strong>."#))
        #expect(pending.text.contains(#"autocomplete="one-time-code""#))
        #expect(pending.text.contains("Text a new code"))

        let wrong = try await browser.post("/account/phone/confirm", form: ["code": "12345", "_csrf_token": csrf(page)])
        #expect(wrong.status == .unprocessableContent)
        #expect(wrong.text.contains("That code is wrong"))

        let code = try await lastCode(to: "+33612345678", in: repo)
        let confirmed = try await browser.post("/account/phone/confirm", form: ["code": code, "_csrf_token": csrf(page)])
        #expect(confirmed.header("Location") == "/account#phone")
        let kept = try await browser.get("/account")
        #expect(kept.text.contains(#"<span class="mono">+33612345678</span>"#))
        #expect(kept.text.contains("Confirmed"))
        #expect(kept.text.contains("New number"))
        #expect(!kept.text.contains("Enter the code we texted"))

        let removed = try await browser.post("/account/phone/remove", form: ["_csrf_token": csrf(page)])
        #expect(removed.header("Location") == "/account#phone")
        #expect(try await repo.get(User.self, id: rex.id)?.phone == nil)
        #expect(!(try await browser.get("/account").text.contains("Confirmed")))
        await app.shutdown()
    }
}

@Test("Five codes an hour per account, at most")
func phoneCodesRateLimited() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (rex, token) = try await AccountsContext(repo: repo).register(email: "rex@vigie.test", password: "a-long-password", organization: "Acme", name: "Rex")
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(rex, token: token)
        let page = try await browser.get("/account")
        for _ in 1 ... 5 {
            let sent = try await browser.post("/account/phone", form: ["phone": "+33612345678", "_csrf_token": csrf(page)])
            #expect(sent.header("Location") == "/account#phone")
        }
        let refused = try await browser.post("/account/phone", form: ["phone": "+33612345678", "_csrf_token": csrf(page)])
        #expect(refused.status == .tooManyRequests)
        #expect(refused.text.contains("Too many codes. Try again in an hour."))
        #expect(try await repo.query(TextMessage.self).all().count == 5)
        await app.shutdown()
    }
}
