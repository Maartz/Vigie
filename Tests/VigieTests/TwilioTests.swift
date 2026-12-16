import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let acmeSid = "AC" + String(repeating: "a1", count: 16)
private let otherSid = "AC" + String(repeating: "b2", count: 16)
private let token = "acme-twilio-token-0123456789"

/// Twilio as the tests see it: accepts `token` and sends whatever is asked.
private func twilio(accepting accepted: String = token) -> RecordingTransport {
    RecordingTransport { request in
        let path = request.url?.path ?? ""
        if path.hasSuffix("/Messages.json") { return (201, #"{"sid":"SM1"}"#) }
        let expected = "Basic " + Data("\(acmeSid):\(accepted)".utf8).base64EncodedString()
        return request.value(forHTTPHeaderField: "Authorization") == expected ? (200, "{}") : (401, #"{"code":20003,"message":"Authenticate"}"#)
    }
}

private func form(_ request: URLRequest) -> [String: String] {
    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    var fields: [String: String] = [:]
    for pair in body.split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? "" }
        fields[parts[0]] = parts.count > 1 ? parts[1] : ""
    }
    return fields
}

@Test("An admin connects Twilio once Twilio accepts the SID and token; the token stays sealed and never shows")
func twilioConnects() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let transport = twilio()
        try await Outbound.$transport.withValue(transport) {
            await #expect(throws: NexusHTTPError.self) {
                try await acme.onCall(as: acme.rex, in: repo).setTexts(sid: acmeSid, token: token, from: "+33 7 00 00 00 00")
            }
            let admin = try await acme.onCall(as: acme.ada, in: repo)

            let malformed = await #expect(throws: ValidationErrors.self) {
                try await admin.setTexts(sid: "SK123", token: "", from: "07")
            }
            #expect(malformed?.fieldErrors["sid"] == ["An Account SID is AC followed by 32 letters and digits"])
            #expect(malformed?.fieldErrors["token"] == ["Paste the auth token"])
            #expect(malformed?.fieldErrors["from"] != nil)

            let refused = await #expect(throws: ValidationErrors.self) {
                try await admin.setTexts(sid: acmeSid, token: "wrong", from: "+33 7 00 00 00 00")
            }
            #expect(refused?.fieldErrors["token"] == ["Twilio refused this SID and token"])
            #expect(try await repo.getOrFail(Organization.self, id: acme.organization.id).twilioAccountSid == nil)

            try await admin.setTexts(sid: acmeSid, token: token, from: "+33 7 00 00 00 00")
            let check = try #require(transport.requests.last)
            #expect(check.url?.absoluteString == "https://api.twilio.com/2010-04-01/Accounts/\(acmeSid).json")

            let saved = try await repo.getOrFail(Organization.self, id: acme.organization.id)
            #expect(saved.twilioFrom == "+33700000000")
            #expect(saved.twilioAuthTokenSealed?.contains(token) == false)
            #expect(TwilioAccount.setup(of: saved) == .ready(TwilioAccount(sid: acmeSid, token: token, from: "+33700000000")))

            // An empty token keeps the current one.
            try await admin.setTexts(sid: acmeSid, token: "", from: "+33 7 00 00 00 01")
            #expect(try await repo.getOrFail(Organization.self, id: acme.organization.id).twilioFrom == "+33700000001")

            let events = try await AuditLog.events(of: acme.organization.id, in: repo)
            #expect(events.first?.action == "on_call.texts_configured")
            #expect(events.allSatisfy { !$0.details.contains(token) })

            // The modal: the SID and the number, never the token; the URL for replies.
            let modal = try await connect(OrganizationLive(), at: "/organization/on-call?texts", as: acme.ada, in: acme.organization.id, repo: repo)
            let html = await modal.html
            #expect(html.contains(acmeSid))
            #expect(!html.contains(token))
            #expect(html.contains(try TwilioController.url(of: acme.organization.id)))
            #expect(html.contains("Leave it empty to keep the current token."))
            let tab = try await connect(OrganizationLive(), at: "/organization/on-call", as: acme.owen, in: acme.organization.id, repo: repo)
            #expect(await tab.html.contains("Twilio, from +33700000001 (account ACa1a1…)."))

            try await admin.removeTexts()
            #expect(try await repo.getOrFail(Organization.self, id: acme.organization.id).twilioAuthTokenSealed == nil)
            #expect(try await AuditLog.events(of: acme.organization.id, in: repo).first?.action == "on_call.texts_removed")
        }
    }
}

@Test("Twilio's network failure keeps nothing and names no secret")
func twilioUnreachable() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        // Tests have no network unless they bring a transport.
        let refused = await #expect(throws: ValidationErrors.self) {
            try await acme.onCall(as: acme.ada, in: repo).setTexts(sid: acmeSid, token: token, from: "+33700000000")
        }
        #expect(refused?.fieldErrors["token"] == ["Vigie couldn't reach Twilio. Try again."])

        let rejected = TwilioAccount(sid: acmeSid, token: token, from: "+33700000000")
        await Outbound.$transport.withValue(RecordingTransport { _ in (400, #"{"code":21211,"message":"Invalid 'To' Phone Number"}"#) }) {
            do {
                try await rejected.text(to: "+1", body: "hi")
                Issue.record("A rejected text didn't throw")
            } catch {
                #expect("\(error)" == "Twilio error 21211: Invalid 'To' Phone Number")
            }
        }
    }
}

@Test("An incident texts whoever is on call through the organization's own Twilio account")
func pageGoesThroughTwilio() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let transport = twilio()
        try await Outbound.$transport.withValue(transport) {
            let paged = try await Paged(in: repo)
            try await paged.acme.onCall(as: paged.acme.ada, in: repo).setTexts(sid: acmeSid, token: token, from: "+33700000000")
            // Another organization's account, which must not send Acme's texts.
            let (other, _) = try await OrganizationsContext(repo: repo).create(name: "Other", admin: makeUser("other@vigie.test", in: repo))
            _ = try await repo.update(Organization.self, id: other.id, Changes<Organization>()
                .setting(\.twilioAccountSid, to: otherSid).setting(\.twilioFrom, to: "+33799999999")
                .setting(\.twilioAuthTokenSealed, to: try Sealed.seal("other-token", label: TwilioAccount.tokenLabel)))

            try await paged.record("down", failure: "Connection refused")
            let sent = transport.requests.filter { $0.url?.path.hasSuffix("/Messages.json") == true }
            #expect(sent.count == 1)
            let request = try #require(sent.first)
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://api.twilio.com/2010-04-01/Accounts/\(acmeSid)/Messages.json")
            let fields = form(request)
            #expect(fields["To"] == "+33610000000")
            #expect(fields["From"] == "+33700000000")
            #expect(fields["Body"]?.hasPrefix("Vigie: Payments webhooks is down (Connection refused). Reply 1 to take it.") == true)
            // Kept for the incident's page too.
            #expect(try await paged.texts().map(\.phone) == ["+33610000000"])
        }
    }
}

@Test("A text Twilio refuses stays queued, to be tried again")
func refusedTextStaysQueued() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await Outbound.$transport.withValue(twilio()) {
            try await paged.acme.onCall(as: paged.acme.ada, in: repo).setTexts(sid: acmeSid, token: token, from: "+33700000000")
        }
        // As with a mail: the failure goes up, and the alert waits for the retry.
        await Outbound.$transport.withValue(RecordingTransport { _ in (401, #"{"code":20003,"message":"Authenticate"}"#) }) {
            await #expect(throws: (any Error).self) { try await paged.record("down", failure: "Connection refused") }
        }
        #expect(try await repo.query(MonitorAlert.self).all().map(\.channel) == [.sms])
        #expect(try await paged.texts().isEmpty)
    }
}

@Test("Twilio's signature: HMAC-SHA1 of the URL and the sorted parameters, in base64")
func twilioSignature() {
    // Computed apart, with Python's hmac module.
    let url = "https://vigie.example/webhooks/twilio/0b6f3c1e-0000-4000-8000-000000000001"
    let parameters = ["From": "+33612345678", "Body": "1", "To": "+33700000000", "MessageSid": "SM123"]
    #expect(TwilioAccount.signature(url: url, parameters: parameters, token: "test-auth-token") == "s2AtnMV5diPrmfwXJTOnwccLS9E=")
    let account = TwilioAccount(sid: acmeSid, token: "test-auth-token", from: "+33700000000")
    #expect(account.signed("s2AtnMV5diPrmfwXJTOnwccLS9E=", url: url, parameters: parameters))
    #expect(!account.signed("s2AtnMV5diPrmfwXJTOnwccLS9F=", url: url, parameters: parameters))
    #expect(!account.signed("s2AtnMV5diPrmfwXJTOnwccLS9E=", url: url, parameters: parameters.merging(["Body": "2"]) { $1 }))
}

@Test("A reply 1 through Twilio's signed webhook takes the incident; anything unsigned is refused")
func twilioReplyTakes() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let transport = twilio()
        try await Outbound.$transport.withValue(transport) {
            let paged = try await Paged(in: repo)
            let acmeId = paged.acme.organization.id
            try await paged.acme.onCall(as: paged.acme.ada, in: repo).setTexts(sid: acmeSid, token: token, from: "+33700000000")
            try await paged.record("down", failure: "Connection refused")

            let app = try await TestApp(Vigie.self, repository: repo)
            let browser = app.browser()
            let path = "/webhooks/twilio/\(acmeId.uuidString.lowercased())"
            let reply = ["From": "+33610000000", "To": "+33700000000", "Body": " 1 ", "MessageSid": "SM9"]
            let signature = TwilioAccount.signature(url: try TwilioController.url(of: acmeId), parameters: reply, token: token)

            let unsigned = try await browser.post(path, form: reply)
            #expect(unsigned.status == .forbidden)
            let forged = try await browser.post(path, form: reply.merging(["Body": "1"]) { $1 }, headers: ["X-Twilio-Signature": signature])
            #expect(forged.status == .forbidden)
            #expect(try await paged.incident().assigneeId == nil)

            // An organization without Twilio has no webhook.
            let (other, _) = try await OrganizationsContext(repo: repo).create(name: "Other", admin: makeUser("other@vigie.test", in: repo))
            #expect(try await browser.post("/webhooks/twilio/\(other.id.uuidString.lowercased())", form: reply, headers: ["X-Twilio-Signature": signature]).status == .notFound)

            let signed = try await browser.post(path, form: reply, headers: ["X-Twilio-Signature": signature])
            #expect(signed.status == .ok)
            #expect(signed.text == "<Response/>")
            #expect(signed.header("Content-Type") == "text/xml")
            #expect(try await paged.incident().assigneeId == paged.acme.rex.id)
            #expect(try await paged.feed().contains { $0.kind == .takenByText })
            // The answer goes out through Twilio as well.
            let answer = try #require(transport.requests.last)
            #expect(form(answer)["Body"]?.hasPrefix("Vigie: you have the Payments webhooks incident.") == true)
            await app.shutdown()
        }
    }
}

@Test("A reply through another organization's webhook takes nothing")
func twilioReplyStaysInItsOrganization() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        try await Outbound.$transport.withValue(twilio()) {
            let paged = try await Paged(in: repo)
            try await paged.record("down", failure: "Connection refused")
            let (other, _) = try await OrganizationsContext(repo: repo).create(name: "Other", admin: makeUser("other@vigie.test", in: repo))
            try await OnCallContext.reply(from: "+33610000000", body: "1", organization: other.id, repo: repo)
            #expect(try await paged.incident().assigneeId == nil)
            try await OnCallContext.reply(from: "+33610000000", body: "1", organization: paged.acme.organization.id, repo: repo)
            #expect(try await paged.incident().assigneeId == paged.acme.rex.id)
        }
    }
}

@Test("In production without Twilio, a page goes by mail only and the feed says why")
func noTwilioInProduction() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        try await Texts.$outboxFallback.withValue(false) {
            let mails = try await paged.record("down", failure: "Connection refused")
            #expect(mails.map(\.to) == ["rex@acme.test"])
            #expect(try await paged.texts().isEmpty)
            #expect(try await repo.query(MonitorAlert.self).all().isEmpty)
            #expect(try await paged.feed().contains { $0.body == "Texts aren't set up: the page went by mail only." })

            // Nor can anyone confirm a number.
            let refused = await #expect(throws: ValidationErrors.self) {
                try await AccountsContext(repo: repo).sendPhoneCode(to: "+33611111111", for: paged.acme.ada, organization: paged.acme.organization.id)
            }
            #expect(refused?.fieldErrors["phone"] == ["Your organization hasn't set up texts yet: ask an admin."])

            let tab = try await connect(OrganizationLive(), at: "/organization/on-call", as: paged.acme.ada, in: paged.acme.organization.id, repo: repo)
            #expect(await tab.html.contains("Not set up. On-call needs texts: connect a Twilio account. Until then, pages go by mail only."))
        }
    }
}

@Test("A token sealed under another key no longer opens: the tab says so, and pages go by mail")
func unreadableTwilioToken() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let paged = try await Paged(in: repo)
        let elsewhere = try Sealed.seal(token, label: TwilioAccount.tokenLabel, environment: ["ROOST_SECRET_KEY_BASE": String(repeating: "x", count: 48)])
        _ = try await repo.update(Organization.self, id: paged.acme.organization.id, Changes<Organization>()
            .setting(\.twilioAccountSid, to: acmeSid).setting(\.twilioFrom, to: "+33700000000").setting(\.twilioAuthTokenSealed, to: elsewhere))
        let organization = try await repo.getOrFail(Organization.self, id: paged.acme.organization.id)
        #expect(TwilioAccount.setup(of: organization) == .unreadable(sid: acmeSid, from: "+33700000000"))

        try await Texts.$outboxFallback.withValue(false) {
            let mails = try await paged.record("down", failure: "Connection refused")
            #expect(mails.map(\.to) == ["rex@acme.test"])
            #expect(try await paged.texts().isEmpty)
        }
        let tab = try await connect(OrganizationLive(), at: "/organization/on-call", as: paged.acme.ada, in: paged.acme.organization.id, repo: repo)
        #expect(await tab.html.contains("Re-enter the Twilio token: Vigie can"))
    }
}
