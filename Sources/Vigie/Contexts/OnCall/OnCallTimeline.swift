import Foundation

/// Who is on call over the next days, as the On-call tab draws it: a row for each person,
/// with a bar for each stretch they're on call, covers apart; and, for small screens and
/// screen readers, each day in words. Pure: it reads the rotation and its covers.
struct OnCallTimeline: Sendable {
    struct Bar: Sendable {
        let id: String
        /// Where it starts and ends, in percent of the timeline.
        let from: Double
        let to: Double
        let cover: Bool
        /// "Sam Okafor for Rex Alvarez · Thu 17 Dec, 18:00 to Fri 18 Dec, 08:00".
        let title: String

        var style: String {
            String(format: "--from: %.3f%%; --to: %.3f%%", from, to)
        }
    }

    struct Row: Sendable {
        let id: UUID
        let name: String
        let bars: [Bar]
    }

    struct Day: Sendable {
        let id: String
        /// "Wed 16".
        let label: String
        let weekend: Bool
        let today: Bool
        /// "Rex Alvarez until 09:00, then Sam Okafor from 09:00".
        let people: String
    }

    let days: [Day]
    let rows: [Row]
    /// Where now falls, in percent.
    let now: Double

    init(schedule: OnCallSchedule, covers: [OnCallCover], now date: Date, days count: Int = 14, name: (UUID) -> String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = schedule.timeZone
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: count, to: start)!
        let span = end.timeIntervalSince(start)
        func percent(_ instant: Date) -> Double {
            min(100, max(0, instant.timeIntervalSince(start) / span * 100))
        }

        // Who is on call, stretch after stretch, from today's midnight.
        var stretches: [(user: UUID, from: Date, to: Date, cover: Bool)] = []
        var instant = start
        while instant < end, let now = schedule.resolve(covers: covers, at: instant) {
            let until = min(now.until, end)
            guard until > instant else { break }
            if let last = stretches.last, last.user == now.user, last.cover == (now.cover != nil), last.to == instant {
                stretches[stretches.count - 1].to = until
            } else {
                stretches.append((now.user, instant, until, now.cover != nil))
            }
            instant = until
        }

        let time = DateFormatter()
        time.locale = Locale(identifier: "en_GB")
        time.timeZone = schedule.timeZone
        time.dateFormat = "HH:mm"
        func title(_ stretch: (user: UUID, from: Date, to: Date, cover: Bool)) -> String {
            var who = name(stretch.user)
            if stretch.cover, let planned = schedule.shift(at: stretch.from)?.member {
                who += " for \(name(planned))"
            }
            return "\(who) · \(OnCallContext.spoken(stretch.from, in: schedule.timeZone)) to \(OnCallContext.spoken(stretch.to, in: schedule.timeZone))"
        }

        // The rotation's members in their turn, then whoever only covers.
        let order = schedule.members + stretches.map(\.user).filter { !schedule.members.contains($0) }
        var seen = Set<UUID>()
        rows = order.filter { seen.insert($0).inserted }.compactMap { user in
            let bars = stretches.enumerated().filter { $0.element.user == user }.map { index, stretch in
                Bar(id: "\(user)-\(index)", from: percent(stretch.from), to: percent(stretch.to), cover: stretch.cover, title: title(stretch))
            }
            // The rotation's members keep their row, empty or not: the whole turn shows.
            return bars.isEmpty && !schedule.members.contains(user) ? nil : Row(id: user, name: name(user), bars: bars)
        }

        let label = DateFormatter()
        label.locale = Locale(identifier: "en_GB")
        label.timeZone = schedule.timeZone
        label.dateFormat = "EEE d"
        days = (0 ..< count).map { offset in
            let dayStart = calendar.date(byAdding: .day, value: offset, to: start)!
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)!
            let people = stretches.filter { $0.from < dayEnd && $0.to > dayStart }.map { stretch in
                name(stretch.user)
                    + (stretch.from > dayStart ? " from \(time.string(from: stretch.from))" : "")
                    + (stretch.to < dayEnd ? " until \(time.string(from: stretch.to))" : "")
            }
            return Day(
                id: label.string(from: dayStart), label: label.string(from: dayStart), weekend: calendar.isDateInWeekend(dayStart),
                today: offset == 0, people: people.isEmpty ? "Nobody" : people.joined(separator: ", then ")
            )
        }
        now = percent(date)
    }
}
