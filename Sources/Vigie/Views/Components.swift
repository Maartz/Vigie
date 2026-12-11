//swiftformat: disable unusedArguments
import Roost

/// "Up", "Down" or "Pending". The dot is round for up and square for down,
/// so the two differ in shape as well as colour.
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

/// One bar per check, oldest on the left, keeping the newest `limit`.
struct UptimeBars: ESWComponent {
    static func render(checks: [Check], limit: Int = 30, wide: Bool = false) -> ESWLiveRender {
        let recent = Array(checks.suffix(limit))
        let empty = Array(0..<(limit - recent.count))
        let up = recent.filter { $0.status == "up" }.count
        let summary = "\(up) of \(recent.count) checks up"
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
    ]

    static func render(name: String) -> ESWLiveRender {
        let path = paths[name] ?? ""
        return #live("""
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d={path} /></svg>
        """)
    }
}

/// Each check's latency since `since`, as a line, oldest on the left. A down check, or more
/// than 5 minutes without a check, breaks the line, so an outage shows as a gap.
struct LatencyChart: ESWComponent {
    static let width = 600.0
    static let height = 120.0

    static func render(checks: [Check], since: Date) -> ESWLiveRender {
        let lines = lines(checks, from: since, to: .now)
        let summary = "Latency of \(checks.count) checks"
        return #live("""
        <svg class="latency-chart" viewBox="0 0 600 120" preserveAspectRatio="none" role="img" aria-label={summary}>
          <polyline :for={line in lines} :key={line} points={line} />
        </svg>
        """)
    }

    /// The `points` of one polyline per run of answered checks: time across, latency up,
    /// scaled so the slowest check touches the top.
    static func lines(_ checks: [Check], from start: Date, to end: Date) -> [String] {
        let peak = Double(max(checks.compactMap(\.latencyMs).max() ?? 1, 1))
        let span = max(end.timeIntervalSince(start), 1)
        var runs: [[String]] = []
        var previous: Date?
        for check in checks {
            guard let latency = check.latencyMs else {
                previous = nil
                continue
            }
            let x = width * check.createdAt.timeIntervalSince(start) / span
            let y = height - 4 - (height - 8) * Double(latency) / peak
            let point = String(format: "%.1f,%.1f", x, y)
            if let previous, check.createdAt.timeIntervalSince(previous) <= 300 {
                runs[runs.count - 1].append(point)
            } else {
                runs.append([point])
            }
            previous = check.createdAt
        }
        // One point draws nothing; doubled, its round caps draw a dot.
        return runs.map { ($0.count == 1 ? $0 + $0 : $0).joined(separator: " ") }
    }
}

extension Date {
    /// The time since this date, such as "2 h 5 min", never less than a minute.
    var elapsed: String {
        elapsed(until: .now)
    }

    /// The time from this date to `end`, such as how long an incident lasted.
    func elapsed(until end: Date) -> String {
        let minutes = max(Int(end.timeIntervalSince(self) / 60), 1)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

