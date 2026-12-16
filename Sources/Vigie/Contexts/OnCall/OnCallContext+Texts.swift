import Foundation
import Roost

/// The Twilio account an organization texts from: admins connect it, and Vigie checks it
/// with Twilio before keeping it.
extension OnCallContext {
    /// Connects `sid` and `token`, sending from `from`. An empty `token` keeps the current
    /// one, since the form never shows it. Nothing is kept unless Twilio accepts them.
    func setTexts(sid rawSid: String, token rawToken: String, from rawFrom: String) async throws {
        let admin = try admin()
        let organizationId = organizationId
        let sid = rawSid.trimmingCharacters(in: .whitespacesAndNewlines)
        var errors = ValidationErrors()
        if sid.range(of: #"^AC[0-9a-fA-F]{32}$"#, options: .regularExpression) == nil {
            errors.add(field: "sid", "An Account SID is AC followed by 32 letters and digits")
        }
        let from = PhoneNumber.normalized(rawFrom)
        if from == nil {
            errors.add(field: "from", "Write the number with its country code, like +1 1234 1234 12")
        }
        var token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty {
            let organization = try await repo.getOrFail(Organization.self, id: organizationId)
            if case let .ready(current) = TwilioAccount.setup(of: organization) {
                token = current.token
            } else {
                errors.add(field: "token", "Paste the auth token")
            }
        }
        guard errors.isValid, let from else { throw errors }

        let account = TwilioAccount(sid: sid, token: token, from: from)
        do {
            try await account.verify()
        } catch let failure as TwilioAccount.Failure {
            switch failure.kind {
            case .refused: throw Self.problem("token", "Twilio refused this SID and token")
            case .unreachable: throw Self.problem("token", "Vigie couldn't reach Twilio. Try again.")
            case .rejected: throw Self.problem("token", failure.description)
            }
        }

        let sealed = try Sealed.seal(token, label: TwilioAccount.tokenLabel)
        try await repo.atomically { tx in
            _ = try await tx.update(
                Organization.self, id: organizationId,
                Changes<Organization>().setting(\.twilioAccountSid, to: sid).setting(\.twilioFrom, to: from)
                    .setting(\.twilioAuthTokenSealed, to: sealed)
            )
            // The account and the number: never the token.
            try await AuditLog.record(
                "on_call.texts_configured", by: admin.user, organization: organizationId,
                subject: ("organization", organizationId.uuidString),
                details: ["account": Self.accountHint(sid), "from": from], in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    /// Disconnects Twilio: texts stop, and pages go by mail.
    func removeTexts() async throws {
        let admin = try admin()
        let organizationId = organizationId
        try await repo.atomically { tx in
            _ = try await tx.update(
                Organization.self, id: organizationId,
                Changes<Organization>().setting(\.twilioAccountSid, to: nil).setting(\.twilioFrom, to: nil)
                    .setting(\.twilioAuthTokenSealed, to: nil)
            )
            try await AuditLog.record(
                "on_call.texts_removed", by: admin.user, organization: organizationId,
                subject: ("organization", organizationId.uuidString), details: [:], in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    /// The start of a SID, enough to recognize the account.
    static func accountHint(_ sid: String) -> String {
        String(sid.prefix(6)) + "…"
    }
}
