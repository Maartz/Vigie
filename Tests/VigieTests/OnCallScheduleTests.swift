import Foundation
import Testing
@testable import Vigie

/// Who is on call, worked out from the rotation alone: no database.
@Suite("On-call schedule")
struct OnCallScheduleTests {
    let rex = UUID(), sam = UUID(), lea = UUID(), max = UUID()
    let paris = TimeZone(identifier: "Europe/Paris")!

    /// An instant written in UTC, like "2027-01-04T08:00:00Z".
    func at(_ iso: String) -> Date {
        try! Date(iso, strategy: .iso8601)
    }

    /// Every Monday at 09:00 in Paris, from Monday 4 January 2027: Rex, then Sam, then Léa.
    var weekly: OnCallSchedule {
        OnCallSchedule(
            cadence: .weekly, weekday: 2, minute: 9 * 60, timeZone: paris,
            startsAt: at("2027-01-04T08:00:00Z"), members: [rex, sam, lea]
        )
    }

    @Test("Each Monday at 09:00 the next member takes over, in turn")
    func weeklyRotationTurns() {
        #expect(weekly.shift(at: at("2027-01-05T12:00:00Z"))?.member == rex)
        #expect(weekly.shift(at: at("2027-01-11T07:59:00Z"))?.member == rex)
        #expect(weekly.shift(at: at("2027-01-11T08:00:00Z"))?.member == sam)
        #expect(weekly.shift(at: at("2027-01-18T08:00:00Z"))?.member == lea)
        #expect(weekly.shift(at: at("2027-01-25T08:00:00Z"))?.member == rex)
        // Before its start, the rotation runs backwards: the week before was Léa's.
        #expect(weekly.shift(at: at("2027-01-03T12:00:00Z"))?.member == lea)

        let shift = weekly.shift(at: at("2027-01-13T22:00:00Z"))
        #expect(shift == .init(member: sam, start: at("2027-01-11T08:00:00Z"), end: at("2027-01-18T08:00:00Z")))
    }

    @Test("Each day at 09:00 the next member takes over, and the shifts follow each other")
    func dailyRotationTurns() {
        var daily = weekly
        daily.cadence = .daily
        daily.weekday = nil
        #expect(daily.shift(at: at("2027-01-04T10:00:00Z"))?.member == rex)
        #expect(daily.shift(at: at("2027-01-05T10:00:00Z"))?.member == sam)
        #expect(daily.shift(at: at("2027-01-06T10:00:00Z"))?.member == lea)
        #expect(daily.shift(at: at("2027-01-07T10:00:00Z"))?.member == rex)

        let shifts = daily.shifts(from: at("2027-01-04T10:00:00Z"), count: 4)
        #expect(shifts.map(\.member) == [rex, sam, lea, rex])
        #expect(shifts.map(\.start) == [
            at("2027-01-04T08:00:00Z"), at("2027-01-05T08:00:00Z"), at("2027-01-06T08:00:00Z"), at("2027-01-07T08:00:00Z"),
        ])
        #expect(zip(shifts, shifts.dropFirst()).allSatisfy { $0.end == $1.start })
    }

    @Test("The handoff stays at 09:00 local time when the clocks change")
    func handoffKeepsLocalTimeAcrossDST() {
        var daily = weekly
        daily.cadence = .daily
        daily.weekday = nil
        // Paris moves to summer time on Sunday 28 March 2027, at 02:00.
        let shift = daily.shift(at: at("2027-03-27T12:00:00Z"))
        #expect(shift?.start == at("2027-03-27T08:00:00Z"))
        #expect(shift?.end == at("2027-03-28T07:00:00Z"))
        #expect(shift.map { $0.end.timeIntervalSince($0.start) } == TimeInterval(23 * 60 * 60))
        #expect(daily.lastHandoff(atOrBefore: at("2027-03-28T06:59:00Z")) == at("2027-03-27T08:00:00Z"))
    }

    @Test("Editing the members keeps whoever is on call now, and the turn goes on from them")
    func editingKeepsWhoIsOnCall() {
        let now = at("2027-01-12T12:00:00Z")
        #expect(weekly.shift(at: now)?.member == sam)

        let edited = OnCallSchedule.anchored(
            cadence: .weekly, weekday: 2, minute: 9 * 60, timeZone: paris,
            members: [lea, sam, max], keeping: sam, now: now
        )
        let shifts = edited.shifts(from: now, count: 3)
        #expect(shifts.map(\.member) == [sam, max, lea])
        #expect(shifts.first?.start == at("2027-01-11T08:00:00Z"))
        #expect(edited.lastHandoff(atOrBefore: now) == at("2027-01-11T08:00:00Z"))
    }

    @Test("When the person on call leaves the rotation, the first member takes over until the next handoff")
    func removedMemberHandsToFirst() {
        let now = at("2027-01-05T12:00:00Z")
        let edited = OnCallSchedule.anchored(
            cadence: .weekly, weekday: 2, minute: 9 * 60, timeZone: paris,
            members: [lea, sam, max], keeping: rex, now: now
        )
        #expect(edited.shifts(from: now, count: 2).map(\.member) == [lea, sam])
        #expect(edited.shift(at: now)?.start == at("2027-01-04T08:00:00Z"))
    }

    @Test("A rotation without members has nobody on call")
    func emptyRotationHasNobody() {
        var empty = weekly
        empty.members = []
        #expect(empty.shift(at: at("2027-01-05T12:00:00Z")) == nil)
        #expect(empty.shifts(from: at("2027-01-05T12:00:00Z"), count: 3).isEmpty)
    }
}
