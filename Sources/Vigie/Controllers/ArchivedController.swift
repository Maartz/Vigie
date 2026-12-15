import Roost

/// The archived monitors, out of the list's way, for every member: `?page=` pages them.
struct ArchivedController: Controller {
    enum Action: String, ControllerAction {
        case index
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .index: index
        }
    }

    static func index(_ conn: Connection) async throws -> Connection {
        let member = try await Member.current(conn)
        let page = conn.queryParams["page"].flatMap(Int.init) ?? 1
        let (rows, pagination) = try await MonitorsContext(member: member, repo: conn.repo()).archived(page: page)
        return try conn.render(ArchivedView(rows: rows, pagination: pagination), title: "Archived monitors")
    }
}
