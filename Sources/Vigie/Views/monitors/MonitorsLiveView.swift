import Roost

/// What the list opens over itself, from its URL: `?new`, `?peek=<id>`, `?edit=<id>` or
/// `?archive=<id>`.
enum MonitorModal: Sendable {
    case new(FormValues)
    case peek(MonitorShowView)
    case edit(Monitor, FormValues)
    case archive(Monitor, FormValues)

    /// The same modal, with its form as the reader is filling it in.
    func with(_ form: FormValues) -> MonitorModal {
        switch self {
        case .new: .new(form)
        case let .edit(monitor, _): .edit(monitor, form)
        case let .archive(monitor, _): .archive(monitor, form)
        case .peek: self
        }
    }
}

@ESWTemplate("index.live.hesw")
struct MonitorsLiveView {
    let monitors: [MonitorHistory]
    let organizationId: UUID
    /// Admins and responders change monitors; observers only read.
    var canManage = false
    /// For admins: nobody receives the organization's alerts.
    var noResponder = false
    var modal: MonitorModal? = nil
    /// The archived monitors, which Vigie no longer checks.
    var archived: [Monitor] = []
    /// The page of `monitors`.
    var pagination = Pagination(size: MonitorsContext.pageSize)
    /// The header's counts and the monitors down, whatever the page.
    var summary = MonitorSummary()

    /// Where closing a modal goes: the list at its page.
    var listPath: String {
        pagination.number > 1 ? "/monitors?page=\(pagination.number)" : "/monitors"
    }

    /// A banner each for up to three monitors down; past that, one for them all.
    var downBanners: [MonitorHistory] {
        summary.down.count > 3 ? [] : summary.down
    }

    /// "Shop, API, Docs and 4 more are down", when more than three are.
    var manyDown: String? {
        guard summary.down.count > 3 else { return nil }
        let names = summary.down.prefix(3).map(\.monitor.name).joined(separator: ", ")
        return "\(names) and \(summary.down.count - 3) more are down."
    }

    var newForm: FormValues? {
        guard case let .new(form)? = modal else { return nil }
        return form
    }

    /// The card being looked at, as a list of zero or one, for the template's `:for`.
    var peeked: [MonitorShowView] {
        guard case let .peek(page)? = modal else { return [] }
        return [page]
    }

    var editing: Monitor? {
        guard case let .edit(monitor, _)? = modal else { return nil }
        return monitor
    }

    var editForm: FormValues {
        guard case let .edit(_, form)? = modal else { return FormValues([:]) }
        return form
    }

    /// The archive form, as a list of zero or one, for the template's `:for`.
    var archiving: [FormValues] {
        guard case let .archive(_, form)? = modal else { return [] }
        return [form]
    }

    var modalTitle: String {
        switch modal {
        case .new?: "New monitor"
        case let .peek(page)?: page.monitor.name
        case let .edit(monitor, _)?: "Edit \(monitor.name)"
        case let .archive(monitor, _)?: "Archive \(monitor.name)?"
        case nil: ""
        }
    }

    /// The full page each modal opens.
    var modalExpand: String {
        switch modal {
        case let .peek(page)?: "/monitors/\(page.monitor.id)"
        case let .edit(monitor, _)?: "/monitors/\(monitor.id)/edit"
        case let .archive(monitor, _)?: "/monitors/\(monitor.id)?archive"
        default: "/monitors/new"
        }
    }

    var archivedCount: String {
        archived.count == 1 ? "1 monitor" : "\(archived.count) monitors"
    }

    func archivedOn(_ monitor: Monitor) -> String {
        "Archived " + (monitor.archivedAt ?? .now).formatted(date: .abbreviated, time: .omitted)
    }

    var down: [MonitorHistory] {
        summary.down
    }

    var upCount: Int {
        summary.up
    }

    var subtitle: String {
        switch summary.total {
        case 0: "Nothing watched yet"
        case 1: "1 monitor"
        default: "\(summary.total) monitors"
        }
    }

    var averageLatency: String? {
        summary.averageLatency.map { "avg \($0) ms" }
    }

    /// Its latency, or why it's down.
    func latency(_ item: MonitorHistory) -> String {
        if let failure = failure(item) { return failure }
        return item.monitor.lastLatencyMs.map { "\($0) ms " } ?? "-"
    }

    func latencyClass(_ item: MonitorHistory) -> String {
        failure(item) == nil ? "num muted" : "num failure"
    }

    private func failure(_ item: MonitorHistory) -> String? {
        item.monitor.lastStatus == "down" ? item.monitor.lastFailure : nil
    }

    func since(_ item: MonitorHistory) -> String {
        item.downSince.map { "since " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
    }
}
