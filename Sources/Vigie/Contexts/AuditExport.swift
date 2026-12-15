import Roost

/// The organization's audit trail between two days, both included, as CSV, narrowed as
/// the log was when the reader exported it. Rows go out a page at a time, so a long trail
/// never sits in memory whole.
struct AuditExport: Sendable {
    static let header = ["time_utc", "actor", "action", "subject_type", "subject_id", "reason", "details"]
    static let pageSize = 500
    /// The days the form offers first.
    static let defaultDays = 30

    let organization: Organization
    let from: Date
    let through: Date
    /// The search, person and kind of change the log showed; its days are `from` and
    /// `through`, and the CSV always reads oldest first.
    let filter: AuditFilter

    /// The days of `from` and `to`, such as "2026-12-13". Without them: the last 30 days.
    init(
        organization: Organization, from: String?, to: String?, filter: AuditFilter = AuditFilter(), today: Date = .now
    ) throws(ValidationErrors) {
        let range = Self.defaultRange(today: today)
        var errors = ValidationErrors()
        let from = from.flatMap { $0.isEmpty ? nil : $0 }
        let to = to.flatMap { $0.isEmpty ? nil : $0 }
        let start = from.map(UTC.day) ?? range.from
        let end = to.map(UTC.day) ?? range.through
        if start == nil { errors.add(field: "from", "Give the first day as 2026-12-13") }
        if end == nil { errors.add(field: "to", "Give the last day as 2026-12-13") }
        guard let start, let end else { throw errors }
        guard start <= end else {
            errors.add(field: "from", "The first day comes after the last")
            throw errors
        }
        self.organization = organization
        self.from = start
        through = end
        self.filter = AuditFilter(search: filter.search, who: filter.who, what: filter.what)
    }

    /// The last 30 days, today included.
    static func defaultRange(today: Date) -> (from: Date, through: Date) {
        let through = UTC.calendar.startOfDay(for: today)
        return (UTC.calendar.date(byAdding: .day, value: 1 - defaultDays, to: through)!, through)
    }

    var end: Date {
        UTC.calendar.date(byAdding: .day, value: 1, to: through)!
    }

    var filename: String {
        "vigie-audit-\(organization.name.slug)-\(UTC.day(from))-to-\(UTC.day(through)).csv"
    }

    /// Writes the header, then the events oldest first.
    func write(to writer: inout any ResponseBodyWriter, repo: any Repo) async throws {
        try await writer.write(Data(CSV.line(Self.header).utf8))
        let organizationId = organization.id
        let (from, end) = (from, end)
        var after = 0
        while true {
            let page = try await filter.narrow(repo.query(AuditEvent.self))
                .where { $0.organizationId == organizationId && $0.createdAt >= from && $0.createdAt < end && $0.id > after }
                .orderBy(\.id, .asc)
                .limit(Self.pageSize)
                .all()
            guard let last = page.last else { return }
            try await writer.write(Data(page.map { CSV.line(Self.row($0)) }.joined().utf8))
            after = last.id
        }
    }

    static func row(_ event: AuditEvent) -> [String] {
        [UTC.instant(event.createdAt), event.actorEmail, event.action, event.subjectType, event.subjectId,
         event.reason ?? "", event.details]
    }
}
