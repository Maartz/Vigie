import Roost

/// A calendar month in UTC, such as 2026-11.
struct Month: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int

    init(containing date: Date) {
        let parts = UTC.calendar.dateComponents([.year, .month], from: date)
        year = parts.year ?? 1970
        month = parts.month ?? 1
    }

    /// "2026-11", or nil.
    init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), (1 ... 12).contains(month)
        else { return nil }
        self.year = year
        self.month = month
    }

    var start: Date {
        UTC.calendar.date(from: DateComponents(year: year, month: month, day: 1))!
    }

    var end: Date {
        next.start
    }

    var next: Month {
        Month(containing: UTC.calendar.date(byAdding: .month, value: 1, to: start)!)
    }

    var previous: Month {
        Month(containing: UTC.calendar.date(byAdding: .month, value: -1, to: start)!)
    }

    var slug: String {
        String(format: "%04d-%02d", year, month)
    }

    /// "November 2026".
    var name: String {
        "\(UTC.calendar.standaloneMonthSymbols[month - 1]) \(year)"
    }

    static func < (lhs: Month, rhs: Month) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

/// How each monitor of an organization did over a month. Downtime comes from the
/// incidents' feeds, kept for good: from each opening or relapse to the next recovery.
/// Checks are pruned after a week, so they can't say.
struct UptimeReport: Sendable {
    struct Line: Sendable {
        let monitor: Monitor
        /// The part of the month Vigie watched it: from its creation to its archiving.
        let monitored: TimeInterval
        let downtime: TimeInterval
        /// Incidents that started this month.
        let incidents: Int
        let longest: TimeInterval
        /// When Vigie started watching it, if after the month began: its uptime covers less.
        var from: Date? = nil
        /// When it was archived, if before the month ended.
        var until: Date? = nil

        /// "Since 2026-12-09", "Until 2026-12-12", or both; empty for the whole month.
        var coverage: String {
            switch (from, until) {
            case let (from?, until?): "From \(UTC.day(from)) to \(UTC.day(until))"
            case let (from?, nil): "Since \(UTC.day(from))"
            case let (nil, until?): "Until \(UTC.day(until))"
            case (nil, nil): ""
            }
        }

        var uptime: Double? {
            monitored > 0 ? max(0, 1 - downtime / monitored) : nil
        }

        /// "99.95%", rounded down: a month with downtime never shows 100%.
        var uptimeText: String {
            uptime.map { String(format: "%.2f%%", ($0 * 10000).rounded(.down) / 100) } ?? "-"
        }
    }

    static let header = ["monitor", "target", "kind", "monitored_hours", "uptime_percent", "downtime_minutes",
                         "incidents", "longest_outage_minutes", "archived"]

    let organization: Organization
    let month: Month
    let lines: [Line]
    /// The month isn't over yet.
    let isPartial: Bool

    var filename: String {
        "vigie-\(organization.name.slug)-\(month.slug).csv"
    }

    var csv: String {
        CSV.line(Self.header) + lines.map { line in
            CSV.line([
                line.monitor.name, line.monitor.target, line.monitor.kind,
                String(format: "%.1f", line.monitored / 3600),
                line.uptime.map { String(format: "%.2f", ($0 * 10000).rounded(.down) / 100) } ?? "",
                String(format: "%.1f", line.downtime / 60),
                String(line.incidents),
                String(format: "%.1f", line.longest / 60),
                line.monitor.isArchived ? "yes" : "no",
            ])
        }.joined()
    }

    /// One line per monitor, for the monthly mail.
    var summary: [String] {
        lines.map { line in
            var parts = ["\(line.uptimeText) up" + (line.coverage.isEmpty ? "" : " (\(line.coverage.lowercased()))")]
            if line.downtime > 0 { parts.append("\(line.downtime.spoken) down") }
            if line.incidents > 0 { parts.append(line.incidents == 1 ? "1 incident" : "\(line.incidents) incidents") }
            return "\(line.monitor.name): " + parts.joined(separator: ", ")
        }
    }
}

enum Reports {
    /// The months an organization has a report for, newest first: from its creation to now.
    static func months(of organization: Organization, now: Date = .now) -> [Month] {
        let first = Month(containing: organization.createdAt)
        var months = [Month(containing: now)]
        while let last = months.last, last > first {
            months.append(last.previous)
        }
        return months
    }

    static func monthly(of organization: Organization, month: Month, now: Date = .now, in repo: any Repo) async throws -> UptimeReport {
        let organizationId = organization.id
        let (start, end) = (month.start, month.end)
        let monitors = try await repo.query(Monitor.self)
            .where { $0.organizationId == organizationId && $0.createdAt < end }
            .orderBy(\.name, .asc)
            .all()
            .filter { ($0.archivedAt ?? .distantFuture) > start }
        let monitorIds = monitors.map(\.id)
        let incidents = monitorIds.isEmpty ? [] : try await repo.query(Incident.self)
            .where { $0.monitorId.in(monitorIds) && $0.startedAt < end }
            .all()
            .filter { ($0.closedAt ?? .distantFuture) > start }
        let incidentIds = incidents.map(\.id)
        let entries = incidentIds.isEmpty ? [] : try await repo.query(IncidentEntry.self)
            .where { $0.incidentId.in(incidentIds) }
            .orderBy(\.id, .asc)
            .all()
        let feeds = Dictionary(grouping: entries, by: \.incidentId)

        let lines = monitors.map { monitor in
            let window = DateInterval(
                start: max(start, monitor.createdAt),
                end: max(max(start, monitor.createdAt), min(end, now, monitor.archivedAt ?? .distantFuture))
            )
            let own = incidents.filter { $0.monitorId == monitor.id }
            let outages = own.flatMap { incident in
                IncidentLog.outages(in: feeds[incident.id] ?? [], until: min(now, incident.closedAt ?? now))
            }.compactMap { $0.intersection(with: window) }
            return UptimeReport.Line(
                monitor: monitor,
                monitored: window.duration,
                downtime: outages.reduce(0) { $0 + $1.duration },
                incidents: own.filter { $0.startedAt >= start }.count,
                longest: outages.map(\.duration).max() ?? 0,
                from: monitor.createdAt > start ? monitor.createdAt : nil,
                until: monitor.archivedAt.flatMap { $0 < end ? $0 : nil }
            )
        }
        // The worst first, so what needs a look comes before the 100%s.
        let worstFirst = lines.sorted { ($0.uptime ?? 1, $0.monitor.name) < ($1.uptime ?? 1, $1.monitor.name) }
        return UptimeReport(organization: organization, month: month, lines: worstFirst, isPartial: now < end)
    }
}
