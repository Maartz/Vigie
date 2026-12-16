import Roost

/// For the host's health check: answers only when the database does.
@Controller
struct HealthController {
    /// How long the checks may go quiet before `/health/checks` says they stalled.
    static let stallAfter: TimeInterval = 3 * 60

    func show() async throws -> Connection {
        try await conn.repo().executeRawSQL("SELECT 1")
        return conn.text("ok")
    }

    /// For an outside monitor: whether the minute's checks still run. `/health` stays the
    /// host's, which mustn't stop Vigie in the minute after a restart.
    func checks() async throws -> Connection {
        do {
            let (healthy, line) = try await Self.checks(repo: conn.repo())
            return conn.text(line, status: healthy ? .ok : .serviceUnavailable)
        } catch {
            return conn.text("down: the database doesn't answer", status: .serviceUnavailable)
        }
    }

    /// Whether the newest check of an active HTTP monitor is recent, and the line saying so.
    /// A monitor never checked counts from its creation.
    static func checks(repo: any Repo, now: Date = .now) async throws -> (Bool, String) {
        let monitors = try await repo.query(Monitor.self)
            .where { $0.archivedAt.isNull() && $0.kind == "http" }
            .all()
        guard let last = monitors.map({ $0.lastCheckedAt ?? $0.createdAt }).max() else {
            return (true, "ok: nothing to check")
        }
        let age = Swift.max(0, now.timeIntervalSince(last))
        let ago = age < 60 ? "\(Int(age)) s" : "\(Int(age / 60)) min"
        return age < stallAfter ? (true, "ok: last check \(ago) ago") : (false, "stalled: last check \(ago) ago")
    }
}
