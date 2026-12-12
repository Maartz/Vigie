import Roost

@ESWTemplate("edit.esw")
struct MonitorEditView {
    let monitor: Monitor
    let form: FormValues

    init(monitor: Monitor, values: [String: String]? = nil, errors: ValidationErrors = ValidationErrors()) throws {
        self.monitor = monitor
        form = values.map { FormValues($0, errors: errors) } ?? FormValues(monitor, Monitor.editable, errors: errors)
    }
}
