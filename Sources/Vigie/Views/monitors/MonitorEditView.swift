import Roost

@ESWTemplate("edit.esw")
struct MonitorEditView {
    let monitor: Monitor
    var values: [String: String]
    var errors: ValidationErrors

    init(monitor: Monitor, values: [String: String]? = nil, errors: ValidationErrors = ValidationErrors()) throws {
        self.monitor = monitor
        self.errors = errors
        if let values {
            self.values = values
        } else {
            self.values = [
                "name": String(describing: monitor.name),
                "url": String(describing: monitor.url),
                "webhookUrl": monitor.webhookUrl ?? "",
            ]
        }
    }
}
