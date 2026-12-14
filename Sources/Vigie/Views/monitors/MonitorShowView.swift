import Roost

@ESWTemplate("show.live.hesw")
struct MonitorShowView {
    let monitor: Monitor
    let incidents: [Incident]
    let checks: [Check]
    let since: Date
    /// The last read of an https check's certificate.
    var certificate: MonitorCertificate? = nil
    /// Admins and responders change monitors; observers only read.
    var canManage = false
    /// Who archived it, when and why.
    var archival: AuditEvent? = nil
    /// The archive modal's form, while `?archive` opens it.
    var archiveForm: FormValues? = nil
    /// Running or to come, then the last that ended.
    var maintenance: [MaintenanceWindow] = []
    /// The scheduling modal's form, while `?maintenance` opens it.
    var maintenanceForm: FormValues? = nil
    /// Why the last action failed, outside a form, such as ending a window that's over.
    var problem: String? = nil

    static let durationOptions = MaintenanceContext.durations.map { minutes in
        (value: String(minutes), label: minutes < 60 ? "\(minutes) minutes" : minutes == 60 ? "1 hour" : "\(minutes / 60) hours")
    }

    var maintenanceValues: FormValues {
        maintenanceForm ?? FormValues([:])
    }

    /// The rules that refused the window, such as an overlap.
    var maintenanceRefusals: [String] {
        maintenanceValues.errors.modelErrors
    }

    var timeZoneHint: String {
        "In \(TimeZone.current.identifier) time, as Vigie shows it."
    }

    var maintenancePath: String {
        "/monitors/\(monitor.id)?maintenance"
    }

    func windowState(_ window: MaintenanceWindow) -> String {
        window.isActive() ? "Now" : window.isUpcoming() ? "Planned" : "Ended"
    }

    func windowTag(_ window: MaintenanceWindow) -> String {
        window.isActive() ? "tag maintenance" : "tag"
    }

    /// "Dec 14, 2026 at 10:00 PM – 11:00 PM", with the end's day when it differs.
    func windowSpan(_ window: MaintenanceWindow) -> String {
        let start = window.startsAt.formatted(date: .abbreviated, time: .shortened)
        let sameDay = Calendar.current.isDate(window.startsAt, inSameDayAs: window.endsAt)
        let end = window.endsAt.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        return "\(start) – \(end)"
    }

    func canEnd(_ window: MaintenanceWindow) -> Bool {
        controls && !window.isOver()
    }

    func endLabel(_ window: MaintenanceWindow) -> String {
        window.isActive() ? "End now" : "Cancel"
    }

    func endAria(_ window: MaintenanceWindow) -> String {
        window.isActive() ? "End the maintenance now" : "Cancel the maintenance of \(windowSpan(window))"
    }

    /// The archive form, as a list of zero or one, for the template's `:for`.
    var archiving: [FormValues] {
        archiveForm.map { [$0] } ?? []
    }

    var controls: Bool {
        canManage && !monitor.isArchived
    }

    /// "Archived Dec 13, 2026 by ada@acme.test."
    var archivedNote: String {
        let when = (monitor.archivedAt ?? .now).formatted(date: .abbreviated, time: .omitted)
        return archival.map { "Archived \(when) by \($0.actorEmail)." } ?? "Archived \(when)."
    }

    var archivedReason: String {
        archival?.reason ?? ""
    }

    var badgePath: String {
        "/badge/\(monitor.id)"
    }

    var badgeMarkdown: String {
        "![\(monitor.name)](\((try? Roost.url(badgePath)) ?? badgePath))"
    }

    var lastChecked: String {
        monitor.lastCheckedAt.map { $0.elapsed + " ago" } ?? "Not yet"
    }

    var latency: String {
        monitor.lastLatencyMs.map { "\($0) ms" } ?? "—"
    }

    /// Why a site that's down failed its last check. A heartbeat's silence has its own fact.
    var failure: String? {
        monitor.lastStatus == "down" && !monitor.isHeartbeat ? monitor.lastFailure : nil
    }

    var watchingSince: String {
        monitor.createdAt.formatted(date: .abbreviated, time: .omitted)
    }

    var latencySummary: String {
        let latencies = checks.compactMap(\.latencyMs).sorted()
        guard let peak = latencies.last else { return "No answer yet" }
        return "Median \(latencies[latencies.count / 2]) ms, peak \(peak) ms"
    }

    /// The line a heartbeat's cron job runs once it's done.
    var pingCommand: String {
        let path = "/ping/\(monitor.pingToken ?? "")"
        return "curl -fsS --retry 3 \((try? Roost.url(path)) ?? path)"
    }

    /// How long a heartbeat can stay silent before it's down, such as "1 h 6 min".
    var lateAfter: String {
        guard let deadline = monitor.deadline else { return "—" }
        return (monitor.lastCheckedAt ?? monitor.createdAt).elapsed(until: deadline)
    }

    var hasCertificate: Bool {
        monitor.tlsEndpoint != nil
    }

    /// "Expires in 58 days", or why there's no date yet.
    var certificateStatus: String {
        guard let certificate else { return "Not read yet" }
        guard let expiry = certificate.expiresAt else { return "Couldn't read it" }
        let phrase = CertificatesContext.expiryPhrase(expiry, at: .now)
        return phrase.prefix(1).uppercased() + phrase.dropFirst()
    }

    /// In its last 14 days, or already expired: the owner was warned.
    var certificateSoon: Bool {
        guard let expiry = certificate?.expiresAt else { return false }
        return expiry.timeIntervalSinceNow <= CertificatesContext.warningWindow
    }

    var certificateDate: String {
        certificate?.expiresAt?.formatted(date: .abbreviated, time: .omitted) ?? ""
    }

    func started(_ incident: Incident) -> String {
        incident.startedAt.formatted(date: .abbreviated, time: .shortened)
    }

    func lasted(_ incident: Incident) -> String {
        incident.endedAt.map { incident.startedAt.elapsed(until: $0) } ?? "Ongoing"
    }

    /// The incident's war room.
    func roomPath(_ incident: Incident) -> String {
        "/incidents/\(incident.id)"
    }

    /// Closed, or still waiting for a responder to give its cause.
    func closure(_ incident: Incident) -> String {
        incident.isClosed ? "Closed" : "Open"
    }

    func closureClass(_ incident: Incident) -> String {
        incident.isClosed ? "tag" : "tag open"
    }

    static func load(_ id: UUID, _ monitors: MonitorsContext) async throws -> MonitorShowView {
        let monitor = try await monitors.get(id)
        let since = Date.now.addingTimeInterval(-24 * 3600)
        return try await MonitorShowView(
            monitor: monitor, incidents: monitors.incidents(of: monitor),
            checks: monitors.checks(of: monitor, since: since), since: since,
            certificate: monitors.certificate(of: monitor),
            canManage: monitors.member?.can(.manageMonitors) == true,
            archival: monitors.archival(of: monitor),
            maintenance: monitors.maintenance(of: monitor)
        )
    }
}
