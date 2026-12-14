import Roost

/// A monitor's maintenance windows. Every member of its organization reads them; admins
/// and responders schedule one, cancel it before it starts, or end it early. Each change
/// goes to the audit log, with the window's reason.
struct MaintenanceContext: Sendable {
    /// The lengths a window can have, in minutes.
    static let durations = [15, 30, 60, 120, 240, 480, 1440]
    static let reasonLimit = 200
    /// How far ahead a window can start.
    static let horizon: TimeInterval = 90 * 24 * 60 * 60
    /// A start this far in the past still means now: the form may have stayed open a while.
    static let slack: TimeInterval = 10 * 60
    /// How long after a window a failed check isn't news yet: a deploy that ends with the
    /// window may still be starting the site. An answer ends the wait at once.
    static let settle: TimeInterval = 2 * 60
    /// How soon Vigie checks an HTTP monitor again in that time, rather than at the next
    /// minute's round, and how many times at most: a count, not a time, so that a queue
    /// that runs jobs at once, as in tests, doesn't loop for two minutes.
    static let recheck: Duration = .seconds(20)
    static let rechecks = 6
    let member: Member
    let repo: any Repo
    /// What acts for the member, such as an API token, for the audit log.
    var via: String? = nil
    /// For the check at a window's end. Without it, the next minute's round checks.
    var jobs: (any RoostJobQueue)? = nil

    /// The window that ended less than `settle` ago for `monitor`, if any.
    static func settling(for monitor: UUID, at now: Date = .now, in repo: any Repo) async throws -> MaintenanceWindow? {
        let since = now.addingTimeInterval(-settle)
        return try await repo.query(MaintenanceWindow.self)
            .where { $0.monitorId == monitor && $0.endsAt <= now && $0.endsAt > since }
            .orderBy(\.endsAt, .desc)
            .first()
    }

    /// When the last window of `monitor` that's over ended.
    static func lastEnd(for monitor: UUID, at now: Date = .now, in repo: any Repo) async throws -> Date? {
        try await repo.query(MaintenanceWindow.self)
            .where { $0.monitorId == monitor && $0.endsAt <= now }
            .orderBy(\.endsAt, .desc)
            .first()?.endsAt
    }

    /// The window running now for `monitor`, if any.
    static func active(for monitor: UUID, at now: Date = .now, in repo: any Repo) async throws -> MaintenanceWindow? {
        try await repo.query(MaintenanceWindow.self)
            .where { $0.monitorId == monitor && $0.startsAt <= now && $0.endsAt > now }
            .first()
    }

    /// A `datetime-local` field's value, such as "2026-12-14T22:00", in the server's time
    /// zone, which is the one its pages show times in.
    static func parseStart(_ value: String) -> Date? {
        fieldFormat.date(from: value.trimmingCharacters(in: .whitespaces))
    }

    /// `date` as a `datetime-local` field shows it.
    static func startField(_ date: Date) -> String {
        fieldFormat.string(from: date)
    }

    private static var fieldFormat: DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .current
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return format
    }

    /// Schedules a window of `minutes` from `startsAt`, which may be now. Two windows of a
    /// monitor never overlap.
    @discardableResult
    func schedule(
        _ monitorId: UUID, startsAt: Date?, minutes: Int, reason: String, now: Date = .now
    ) async throws -> MaintenanceWindow {
        try authorize()
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        var errors = ValidationErrors()
        if reason.isEmpty {
            errors.add(field: "reason", "Give the reason")
        } else if reason.count > Self.reasonLimit {
            errors.add(field: "reason", "Keep the reason under 200 characters")
        }
        if !Self.durations.contains(minutes) {
            errors.add(field: "minutes", "Choose a duration")
        }
        if let startsAt, startsAt < now.addingTimeInterval(-Self.slack) {
            errors.add(field: "starts_at", "Start it now or later")
        } else if let startsAt, startsAt > now.addingTimeInterval(Self.horizon) {
            errors.add(field: "starts_at", "Start it within 90 days")
        } else if startsAt == nil {
            errors.add(field: "starts_at", "Pick when it starts")
        }
        guard errors.isValid, let startsAt else { throw errors }

        let start = max(startsAt, now)
        let end = start.addingTimeInterval(TimeInterval(minutes * 60))
        let organizationId = member.organizationId
        let user = member.user
        let via = via
        let (window, monitor) = try await repo.atomically { tx in
            // Locked: two people scheduling at once each see the other's window.
            guard let monitor = try await tx.query(Monitor.self)
                .where({ $0.id == monitorId && $0.organizationId == organizationId }).lock(.update).first()
            else {
                throw NexusHTTPError(.notFound, message: "No monitor here")
            }
            guard !monitor.isArchived else { throw Self.refusal("Vigie no longer checks an archived monitor") }
            let overlap = try await tx.query(MaintenanceWindow.self)
                .where { $0.monitorId == monitorId && $0.startsAt < end && $0.endsAt > start }
                .first()
            guard overlap == nil else { throw Self.refusal("\(monitor.name) already has a maintenance window then") }

            var window = MaintenanceWindow()
            window.monitorId = monitorId
            window.startsAt = start
            window.endsAt = end
            window.reason = reason
            window.createdBy = user.id
            let saved = try await tx.insert(window)
            try await AuditLog.record(
                "maintenance.scheduled", by: user, via: via, organization: organizationId, subject: ("monitor", monitorId.uuidString),
                details: ["monitor": monitor.name, "window": Self.span(start, end)], reason: reason, in: tx
            )
            return (saved, monitor)
        }
        await MonitorEvent.broadcast(for: monitor)
        await checkAtEnd(of: monitor, at: window.endsAt, now: now)
        return window
    }

    /// Cancels a window that hasn't started, or ends a running one now. A window that's
    /// over stays as it was.
    func cancel(_ windowId: UUID, now: Date = .now) async throws {
        try authorize()
        let organizationId = member.organizationId
        let user = member.user
        let via = via
        let (monitor, endedNow) = try await repo.atomically { tx in
            guard let window = try await tx.query(MaintenanceWindow.self).where({ $0.id == windowId }).lock(.update).first(),
                  let monitor = try await tx.get(Monitor.self, id: window.monitorId),
                  monitor.organizationId == organizationId
            else {
                throw NexusHTTPError(.notFound, message: "No maintenance window here")
            }
            if window.isOver(at: now) {
                throw Self.refusal("This maintenance window is over")
            } else if window.isUpcoming(at: now) {
                try await tx.delete(MaintenanceWindow.self, id: windowId)
                try await AuditLog.record(
                    "maintenance.cancelled", by: user, via: via, organization: organizationId, subject: ("monitor", monitor.id.uuidString),
                    details: ["monitor": monitor.name, "window": Self.span(window.startsAt, window.endsAt)], in: tx
                )
                return (monitor, false)
            } else {
                // Running, so it started at `now` at the latest.
                let end = now
                _ = try await tx.update(MaintenanceWindow.self, id: windowId, Changes<MaintenanceWindow>().setting(\.endsAt, to: end))
                try await AuditLog.record(
                    "maintenance.ended", by: user, via: via, organization: organizationId, subject: ("monitor", monitor.id.uuidString),
                    details: ["monitor": monitor.name, "window": Self.span(window.startsAt, end)], in: tx
                )
                return (monitor, true)
            }
        }
        await MonitorEvent.broadcast(for: monitor)
        if endedNow {
            await checkAtEnd(of: monitor, at: now, now: now)
        }
    }

    /// Checks an HTTP monitor a second after its window ends, rather than at the next
    /// minute's round; a heartbeat waits for its ping. The job of a window cancelled before
    /// it started only checks once more. A push that fails costs that minute, no more.
    private func checkAtEnd(of monitor: Monitor, at end: Date, now: Date) async {
        guard !monitor.isHeartbeat, let jobs else { return }
        let delay = Duration.seconds(max(0, end.timeIntervalSince(now)) + 1)
        try? await jobs.push(CheckMonitorJob.self, parameters: .init(monitorID: monitor.id, rechecks: 0), options: JobOptions(delay: delay))
    }

    /// "2026-12-14 22:00 → 23:00 UTC", with the end's day when it differs.
    static func span(_ start: Date, _ end: Date) -> String {
        let from = UTC.minute(start)
        let to = UTC.minute(end)
        let sameDay = from.prefix(10) == to.prefix(10)
        return "\(from) → \(sameDay ? String(to.dropFirst(11)) : to) UTC"
    }

    private func authorize() throws {
        guard member.can(.manageMonitors) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
    }

    private static func refusal(_ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(message)
        return errors
    }
}
