import Roost

/// A closed incident's post-mortem: a page to print or save as PDF, and a Markdown file.
/// Every member of the incident's organization reads it, as they read its room.
/// And the rail's Take, which opens the room of the incident it took.
struct IncidentController: Controller {
    enum Action: String, ControllerAction {
        case take, postmortem, markdown
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .take: take
        case .postmortem: postmortem
        case .markdown: markdown
        }
    }

    /// Takes an incident nobody has: someone who took it first keeps it.
    static func take(_ conn: Connection) async throws -> Connection {
        guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)) else {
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
        let postmortem = try await load(conn)
        return try conn.render(PostmortemView(postmortem: postmortem), title: "Post-mortem: \(postmortem.title)")
    }

    static func markdown(_ conn: Connection) async throws -> Connection {
        let postmortem = try await load(conn)
        return conn.download(postmortem.markdown(), filename: postmortem.filename, contentType: "text/markdown; charset=utf-8")
    }

    private static func load(_ conn: Connection) async throws -> Postmortem {
        guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)) else {
            throw NexusHTTPError(.notFound, message: "No incident here")
        }
        let incidents = try await IncidentsContext(conn, incident: id)
        guard let postmortem = try await Postmortem(room: incidents.room(id)) else {
            throw NexusHTTPError(.conflict, message: "Close the incident first: its post-mortem needs the cause")
        }
        return postmortem
    }
}
