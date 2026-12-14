//swiftformat: disable unusedArguments
import Roost

/// "Up", "Down", "Maintenance" or "Pending". The dot is round for up, square for down and
/// a ring for maintenance, so they differ in shape as well as colour.
struct StatusPill: ESWComponent {
    static func render(status: String?, small: Bool = false) -> ESWLiveRender {
        let kind = status ?? "pending"
        let classes = small ? "pill small " + kind : "pill " + kind
        let label = kind.capitalized
        return #live("""
        <span class={classes}><span class="dot"></span>{label}</span>
        """)
    }
}

/// Previous and next links under a long list, with where the reader is: "26–50 of 120".
/// `path` is the list's URL, without a query.
struct Pager: ESWComponent {
    static func render(pagination: Pagination, path: String) -> ESWLiveRender {
        let previous = "\(path)?page=\(pagination.number - 1)"
        let next = "\(path)?page=\(pagination.number + 1)"
        let range = pagination.range
        let position = "Page \(pagination.number) of \(pagination.pages)"
        return #live("""
        <nav class="pager" aria-label="Pages">
          <a :if={pagination.hasPrevious} class="btn small" href={previous} rel="prev" esw-patch>Previous</a>
          <span :if={!pagination.hasPrevious} class="btn small" aria-disabled="true">Previous</span>
          <span class="pager-range">{range}<span class="visually-hidden">, {position}</span></span>
          <a :if={pagination.hasNext} class="btn small" href={next} rel="next" esw-patch>Next</a>
          <span :if={!pagination.hasNext} class="btn small" aria-disabled="true">Next</span>
        </nav>
        """)
    }
}

/// One bar per check, oldest on the left, keeping the newest `limit`.
struct UptimeBars: ESWComponent {
    static func render(checks: [Check], limit: Int = 30, wide: Bool = false) -> ESWLiveRender {
        let recent = Array(checks.suffix(limit))
        let empty = Array(0..<(limit - recent.count))
        let up = recent.filter { $0.status == "up" }.count
        let maintenance = recent.filter { $0.status == Check.maintenance }.count
        let summary = "\(up) of \(recent.count - maintenance) checks up" + (maintenance > 0 ? ", \(maintenance) during maintenance" : "")
        let classes = wide ? "bars wide" : "bars"
        return #live("""
        <div class={classes} role="img" aria-label={summary}>
          <span :for={slot in empty} :key={slot} class="empty"></span>
          <span :for={check in recent} :key={check.id} class={check.status}></span>
        </div>
        """)
    }
}

/// A panel. `flush` drops the padding, for a table that scrolls inside it.
struct Card: ESWComponent {
    static func render(flush: Bool = false, content: ESWLiveRender = .empty) -> ESWLiveRender {
        let classes = flush ? "card flush" : "card"
        return #live("""
        <section class={classes}>{content}</section>
        """)
    }
}

/// A submit button; `primary` for the page's main action.
struct Button: ESWComponent {
    static func render(primary: Bool = false, content: ESWLiveRender = .empty) -> ESWLiveRender {
        let classes = primary ? "btn primary" : "btn"
        return #live("""
        <button type="submit" class={classes}>{content}</button>
        """)
    }
}

/// A stroke icon in the text's colour. It's decorative: label the link or button around it.
struct Icon: ESWComponent {
    static let paths = [
        "eye": "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6 3 3 0 1 0 0-6z",
        "pencil": "M4 20h4L19 9l-4-4L4 16v4z",
        "trash": "M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13",
        "alert": "M12 3 2 21h20L12 3zM12 10v5M12 18h.01",
        "expand": "M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7",
        "x": "M18 6 6 18M6 6l12 12",
        "copy": "M9 9h12v12H9zM5 15H3V3h12v2",
        "archive": "M3 4h18v4H3zM5 8v12h14V8M10 12h4",
    ]

    static func render(name: String) -> ESWLiveRender {
        let path = paths[name] ?? ""
        return #live("""
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d={path} /></svg>
        """)
    }
}

/// Each check's latency since `since`. Chart.js draws it in the browser, through the
/// `LatencyChart` hook in `Public/js/hooks.js`.
struct LatencyChart: ESWComponent {
    static func render(checks: [Check], since: Date) -> ESWLiveRender {
        let points = points(checks)
        let from = Int(since.timeIntervalSince1970 * 1000)
        let summary = "Latency of \(checks.count) checks"
        return #live("""
        <div id="latency-chart" class="latency-chart" esw-hook="LatencyChart" data-points={points} data-since={from}>
          <canvas esw-ignore role="img" aria-label={summary}></canvas>
        </div>
        """)
    }

    /// Each check as `[milliseconds since 1970, latency]`, in JSON; `null` for a down check.
    static func points(_ checks: [Check]) -> String {
        let points = checks.map { [Int($0.createdAt.timeIntervalSince1970 * 1000), $0.latencyMs] }
        return (try? String(decoding: JSONEncoder().encode(points), as: UTF8.self)) ?? "[]"
    }
}

extension Date {
    /// The time since this date, such as "2 h 5 min", never less than a minute.
    var elapsed: String {
        elapsed(until: .now)
    }

    /// The time from this date to `end`, such as how long an incident lasted.
    func elapsed(until end: Date) -> String {
        end.timeIntervalSince(self).spoken
    }
}

extension TimeInterval {
    /// Such as "2 h 5 min", never less than a minute.
    var spoken: String {
        let minutes = Swift.max(Int(self / 60), 1)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}


/// A labeled select, rendered the way Roost's `<.input>` renders a field: Roost has no
/// select (FRICTIONS #48). `selected` picks the option while the field is still empty.
struct Select: ESWComponent {
    static func render(field: FormInput, label: String, options: [(value: String, label: String)], selected: String = "") -> ESWLiveRender {
        let current = field.value.isEmpty ? selected : field.value
        let errors = field.errors
        let errorsId = "\(field.name)-errors"
        return #live("""
        <label for={field.name}>{label}</label>
        <select id={field.name} name={field.name} aria-invalid={!errors.isEmpty}>
            <option :for={option in options} :key={option.value} value={option.value} selected={option.value == current}>{option.label}</option>
        </select>
        <div :if={!errors.isEmpty} id={errorsId} class="field-errors" role="alert">
            <p :for={error in errors} :key={error} class="field-error">{error}</p>
        </div>
        """)
    }
}
