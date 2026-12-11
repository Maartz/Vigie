import Roost

@ESWTemplate("new.esw")
struct MonitorNewView {
    var values: [String: String] = [:]
    var errors = ValidationErrors()
}