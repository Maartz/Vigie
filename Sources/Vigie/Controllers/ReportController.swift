import Roost

/// The monthly uptime reports of the reader's organization, for every member: a page per
/// month, and its CSV at `/reports/2026-11.csv`.
struct ReportController: Controller {
    enum Action: String, ControllerAction {
        case index, show
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .index: index
        case .show: show
        }
    }

    /// This month's report, so far.
    static func index(_ conn: Connection) async throws -> Connection {
        conn.redirect(to: "/reports/\(Month(containing: .now).slug)")
    }

    static func show(_ conn: Connection) async throws -> Connection {
        let member = try await Member.current(conn)
        let repo = conn.repo()
        guard let organization = try await repo.get(Organization.self, id: member.organizationId) else {
            throw NexusHTTPError(.notFound, message: "No organization here")
        }
        var name = conn.params["month"] ?? ""
        let csv = name.hasSuffix(".csv")
        if csv {
            name.removeLast(4)
        }
        let months = Reports.months(of: organization)
        guard let month = Month(name), months.contains(month) else {
            throw NexusHTTPError(.notFound, message: "No report for this month")
        }
        let report = try await Reports.monthly(of: organization, month: month, in: repo)
        if csv {
            return conn.download(report.csv, filename: report.filename, contentType: "text/csv; charset=utf-8")
        }
        let view = ReportView(
            report: report,
            previous: months.first { $0 < month },
            next: months.last { $0 > month }
        )
        return try conn.render(view, title: "Uptime report: \(month.name)")
    }
}
