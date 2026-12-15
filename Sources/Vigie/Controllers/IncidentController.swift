import Roost

/// A closed incident's post-mortem: a page to print or save as PDF, and a Markdown file.
/// Every member of the incident's organization reads it, as they read its room; admins and
/// responders write its impact and its follow-ups there.
/// And the rail's Take, which opens the room of the incident it took.
struct IncidentController: Controller {
    enum Action: String, ControllerAction {
        case take, postmortem, markdown, impact, addFollowUp, toggleFollowUp
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .take: take
        case .postmortem: postmortem
        case .markdown: markdown
        case .impact: impact
        case .addFollowUp: addFollowUp
        case .toggleFollowUp: toggleFollowUp
        }
    }

    /// Takes an incident nobody has: someone who took it first keeps it.
    static func take(_ conn: Connection) async throws -> Connection {
        guard let id = conn.param("id", as: UUID.self) else {
            throw NexusHTTPError(.notFound, message: "No incident here")
        }
        let room = "/incidents/\(id)"
        do {
            try await IncidentsContext(conn, incident: id).take(id, onlyIfNobodyHasIt: true)
        } catch let refusal as ValidationErrors {
            return conn.putFlash(.error, refusal.modelErrors.joined(separator: ". ")).redirect(to: room)
        }
        return conn.putFlash(.info, "It's yours").redirect(to: room)
    }

    static func postmortem(_ conn: Connection) async throws -> Connection {
        try await page(conn)
    }

    static func markdown(_ conn: Connection) async throws -> Connection {
        let (postmortem, _) = try await load(conn)
        return conn.download(postmortem.markdown(), filename: postmortem.filename, contentType: "text/markdown; charset=utf-8")
    }

    static func impact(_ conn: Connection) async throws -> Connection {
        let (postmortem, context) = try await load(conn)
        let text = conn.bodyParams["impact"] ?? ""
        do {
            try await context.writeImpact(postmortem.incident.id, text)
        } catch let errors as ValidationErrors {
            return try await page(conn, impactForm: FormValues(["impact": text], errors: errors))
        }
        return conn.putFlash(.info, "Impact saved").redirect(to: "/incidents/\(postmortem.incident.id)/postmortem#impact")
    }

    static func addFollowUp(_ conn: Connection) async throws -> Connection {
        let (postmortem, context) = try await load(conn)
        let values = ["title": conn.bodyParams["title"] ?? "", "owner": conn.bodyParams["owner"] ?? ""]
        do {
            try await context.addFollowUp(
                to: postmortem.incident.id, title: values["title"] ?? "", owner: values["owner"].flatMap(UUID.init(uuidString:))
            )
        } catch let errors as ValidationErrors {
            return try await page(conn, followUpForm: FormValues(values, errors: errors))
        }
        return conn.putFlash(.info, "Follow-up added").redirect(to: "/incidents/\(postmortem.incident.id)/postmortem#follow-ups")
    }

    static func toggleFollowUp(_ conn: Connection) async throws -> Connection {
        let (postmortem, context) = try await load(conn)
        guard let id = conn.param("followUp", as: UUID.self) else {
            throw NexusHTTPError(.notFound, message: "No follow-up here")
        }
        try await context.toggle(id, of: postmortem.incident.id)
        return conn.redirect(to: "/incidents/\(postmortem.incident.id)/postmortem#follow-ups")
    }

    private static func page(_ conn: Connection, impactForm: FormValues? = nil, followUpForm: FormValues? = nil) async throws -> Connection {
        let (postmortem, context) = try await load(conn)
        var view = try await PostmortemView(postmortem: postmortem, canWrite: context.canWrite, owners: context.owners())
        view.impactForm = impactForm
        view.followUpForm = followUpForm ?? FormValues([:])
        let failed = impactForm != nil || followUpForm != nil
        return try conn.render(view, title: "Post-mortem: \(postmortem.title)", status: failed ? .unprocessableContent : .ok)
    }

    private static func load(_ conn: Connection) async throws -> (Postmortem, PostmortemContext) {
        guard let id = conn.param("id", as: UUID.self) else {
            throw NexusHTTPError(.notFound, message: "No incident here")
        }
        let incidents = try await IncidentsContext(conn, incident: id)
        let context = PostmortemContext(member: incidents.member, repo: incidents.repo)
        guard let postmortem = try await Postmortem(room: incidents.room(id), followUps: context.followUps(of: id)) else {
            throw NexusHTTPError(.conflict, message: "Close the incident first: its post-mortem needs the cause")
        }
        return (postmortem, context)
    }
}
