import Foundation
import Roost

/// A rotation's rule, and who it puts on call at any instant. Pure: no database, no clock.
///
/// The handoff happens at `minute` past midnight in `timeZone`, every day or on `weekday`,
/// so 09:00 stays 09:00 when the clocks change.
struct OnCallSchedule: Sendable, Equatable {
    enum Cadence: String, DatabaseValue, CaseIterable, Codable {
        case weekly, daily
    }

    struct Shift: Sendable, Equatable {
        let member: UUID
        let start: Date
        let end: Date
    }

    var cadence: Cadence
    /// `Calendar`'s weekday, where 1 is Sunday; nil for a daily rotation.
    var weekday: Int?
    /// Minutes past midnight, 0..<1440.
    var minute: Int
    var timeZone: TimeZone
    /// A handoff, where `members[0]` takes over.
    var startsAt: Date
    var members: [UUID]

    /// Whoever is on call at `date`, from the handoff before it to the next one.
    func shift(at date: Date) -> Shift? {
        guard !members.isEmpty else { return nil }
        let start = lastHandoff(atOrBefore: date)
        let days = calendar.dateComponents([.day], from: day(of: startsAt), to: day(of: start)).day ?? 0
        // Before `startsAt` the turns run backwards: the remainder must not go negative.
        let turn = (days / step % members.count + members.count) % members.count
        return Shift(member: members[turn], start: start, end: handoff(daysAfter: step, start))
    }

    /// `count` shifts in a row, starting with the one at `date`.
    func shifts(from date: Date, count: Int) -> [Shift] {
        guard var current = shift(at: date) else { return [] }
        var shifts = [current]
        while shifts.count < count, let next = shift(at: current.end) {
            shifts.append(next)
            current = next
        }
        return shifts
    }

    /// The last handoff at `date` or before it.
    func lastHandoff(atOrBefore date: Date) -> Date {
        // How many days back the handoff's weekday is: none for a daily rotation.
        let back = cadence == .daily ? 0 : (calendar.component(.weekday, from: date) - (weekday ?? 2) + 7) % 7
        let handoff = handoff(daysAfter: -back, date)
        return handoff <= date ? handoff : self.handoff(daysAfter: -step, handoff)
    }

    /// The schedule for new rules, keeping `current` on call at `now`: its turn started at the
    /// last handoff. If `current` isn't a member any more, `members[0]` takes over until the
    /// next handoff.
    static func anchored(
        cadence: Cadence, weekday: Int?, minute: Int, timeZone: TimeZone,
        members: [UUID], keeping current: UUID?, now: Date
    ) -> OnCallSchedule {
        var schedule = OnCallSchedule(
            cadence: cadence, weekday: weekday, minute: minute, timeZone: timeZone, startsAt: now, members: members
        )
        let last = schedule.lastHandoff(atOrBefore: now)
        let position = current.flatMap { members.firstIndex(of: $0) } ?? 0
        schedule.startsAt = schedule.handoff(daysAfter: -position * schedule.step, last)
        return schedule
    }

    /// Days from one handoff to the next.
    private var step: Int {
        cadence == .daily ? 1 : 7
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func day(of date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    /// The handoff time on the day `days` days after `date`'s, in local time.
    private func handoff(daysAfter days: Int, _ date: Date) -> Date {
        let day = calendar.date(byAdding: .day, value: days, to: day(of: date))!
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)!
    }
}
