import Roost

/// Where Twilio forwards the texts people send to an organization's number: a reply "1"
/// takes the incident. Twilio signs each request with the organization's token; anything
/// else is refused.
struct TwilioController: Controller {
    static let prefix = "/webhooks/twilio/"

    enum Action: String, ControllerAction {
        case reply
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .reply: reply
        }
    }

    /// The URL Twilio signs: the one pasted in its console, built from `ROOST_URL`.
    static func url(of organization: UUID) throws -> String {
        try Roost.url("\(prefix)\(organization.uuidString.lowercased())")
    }

    static func reply(_ conn: Connection) async throws -> Connection {
        guard let id = conn.params["organization"].flatMap(UUID.init(uuidString:)),
              let organization = try await conn.repo().get(Organization.self, id: id),
              case let .ready(account) = TwilioAccount.setup(of: organization)
        else { return conn.text("Not found", status: .notFound) }

        let parameters = conn.bodyParams
        let signature = conn.request.headerFields[HTTPField.Name("X-Twilio-Signature")!] ?? ""
        guard account.signed(signature, url: try url(of: id), parameters: parameters) else {
            return conn.text("Bad signature", status: .forbidden)
        }
        if let from = parameters["From"], let body = parameters["Body"] {
            try await OnCallContext.reply(from: from, body: body, organization: id, repo: conn.repo())
        }
        // Vigie answers through the API, not here: one way to send.
        var answer = conn.text("<Response/>")
        answer.response.headerFields[.contentType] = "text/xml"
        return answer
    }
}
