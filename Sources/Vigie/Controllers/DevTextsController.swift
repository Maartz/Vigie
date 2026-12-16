import Roost

struct DevTextsController: Controller {
    enum Action: String, ControllerAction {
        case index, reply
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .index: index
        case .reply: reply
        }
    }

    static func index(_ conn: Connection) async throws -> Connection {
        let texts = try await conn.repo().query(TextMessage.self).orderBy(\.createdAt, .desc).limit(200).all()
        return try conn.render(DevTextsView(texts: texts), title: "Texts")
    }

    static func reply(_ conn: Connection) async throws -> Connection {
        let phone = conn.bodyParams["phone"] ?? ""
        let body = (conn.bodyParams["body"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phone.isEmpty, !body.isEmpty else { return conn.redirect(to: "/dev/texts") }
        // As a provider would: the reply goes to Vigie, which may answer it.
        try await OnCallContext.reply(from: phone, body: body, repo: conn.repo())
        return try conn.redirect(to: "/dev/texts#\(DevTextsView.anchor(phone))")
    }
}
