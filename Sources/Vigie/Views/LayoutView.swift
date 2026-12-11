import Roost

@ESWTemplate("layout.esw")
struct LayoutView {
    let conn: Connection
    let title: String
    let content: String

    var user: User? {
        conn.currentUser(User.self)
    }

    func current(_ prefix: String) -> String {
        conn.request.path?.hasPrefix(prefix) == true ? "page" : "false"
    }

    var theme: String {
        conn.request.path?.hasPrefix("/status/") == true ? "light" : ""
    }
}
