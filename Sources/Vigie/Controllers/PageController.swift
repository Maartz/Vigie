import Roost

struct PageController: Controller {
    enum Action: String, ControllerAction {
        case home
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .home: home
        }
    }

    static func home(_ conn: Connection) async throws -> Connection {
        try conn.json(value: ["message": "Welcome to Vigie"])
    }
}