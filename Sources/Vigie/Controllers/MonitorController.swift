import Roost

/// The list is the live page at /monitors, so the resource has no index action.
@Resource(except: [.index])
struct MonitorController {
    static let plugs: [ActionPlug<Action>] = [.plug(requireAuth())]

    func show() async throws -> Connection {
        let monitors = try await context
        let monitor = try await monitors.get(id)
        let incidents = try await monitors.incidents(of: monitor)
        let since = Date.now.addingTimeInterval(-24 * 3600)
        let checks = try await monitors.checks(of: monitor, since: since)
        return try conn.render(MonitorShowView(monitor: monitor, incidents: incidents, checks: checks, since: since), title: monitor.name)
    }
}
