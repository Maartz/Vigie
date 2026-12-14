import Roost

/// A closed incident's post-mortem: a page to print or save as PDF, and a Markdown file.
/// Every member of the incident's organization reads it, as they read its room.
struct IncidentController: Controller {
    enum Action: String, ControllerAction {
        case postmortem, markdown
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .postmortem: postmortem
        case .markdown: markdown
        }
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
