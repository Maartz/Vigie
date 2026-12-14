import Roost

@ESWTemplate("audit.live.hesw")
struct AuditView {
    let events: [AuditEvent]
    var pagination = Pagination(size: AuditLog.pageSize)

    /// The days the export form offers first: the last 30.
    var exportFrom: String {
        UTC.day(AuditExport.defaultRange(today: .now).from)
    }

    var exportTo: String {
        UTC.day(.now)
    }

    func when(_ event: AuditEvent) -> String {
        event.createdAt.formatted(date: .abbreviated, time: .shortened)
    }

    /// The event's details, such as "name: Shop → Shop v2", one per line.
    func details(_ event: AuditEvent) -> [String] {
        let fields = (try? JSONDecoder().decode([String: String].self, from: Data(event.details.utf8))) ?? [:]
        return fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
    }

    func isVigie(_ event: AuditEvent) -> Bool {
        event.actorId == nil
    }
}
