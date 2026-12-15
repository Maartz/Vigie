import Roost

@ESWTemplate("audit.live.hesw")
struct AuditView {
    let events: [AuditEvent]
    var pagination = Pagination(size: AuditLog.pageSize)
    var filter = AuditFilter()
    /// Everyone who has been a member, for "Who".
    var people: [(value: String, label: String)] = []
    var organizationName = ""
    var canManage = false
    /// The CSV of what the log shows.
    var exportPath = "/organization/audit/export.csv"

    static let topicOptions = [(value: "", label: "Every change")]
        + AuditFilter.Topic.allCases.map { (value: $0.rawValue, label: $0.label) }
    static let orderOptions = [(value: "", label: "Newest first"), (value: "oldest", label: "Oldest first")]

    var whoOptions: [(value: String, label: String)] {
        [(value: "", label: "Anyone"), (value: AuditFilter.vigie, label: "Vigie itself")] + people
    }

    var who: String {
        filter.who ?? ""
    }

    var what: String {
        filter.what?.rawValue ?? ""
    }

    var order: String {
        filter.oldestFirst ? "oldest" : ""
    }

    var from: String {
        filter.from.map(UTC.day) ?? ""
    }

    var to: String {
        filter.to.map(UTC.day) ?? ""
    }

    var today: String {
        UTC.day(.now)
    }

    var pagerPath: String {
        filter.path()
    }

    /// "48 events", or "3 events match" once filtered.
    var count: String {
        let events = pagination.total == 1 ? "1 event" : "\(pagination.total) events"
        guard filter.narrows else { return events }
        return switch pagination.total {
        case 0: "No event matches"
        case 1: "1 event matches"
        default: "\(events) match"
        }
    }

    func when(_ event: AuditEvent) -> String {
        UTC.minute(event.createdAt) + " UTC"
    }

    /// The event's details, such as "name: Shop → Shop v2", one per line.
    func details(_ event: AuditEvent) -> [String] {
        let fields = (try? JSONDecoder().decode([String: String].self, from: Data(event.details.utf8))) ?? [:]
        return fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
    }

    /// "Changed a member's role", or the key itself for an action this list doesn't know.
    func actionName(_ event: AuditEvent) -> String {
        AuditLog.actionNames[event.action] ?? event.action
    }

    func isVigie(_ event: AuditEvent) -> Bool {
        event.actorId == nil
    }
}
