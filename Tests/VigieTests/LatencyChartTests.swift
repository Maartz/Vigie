import Foundation
import Testing
@testable import Vigie

@Suite("The latency chart")
struct LatencyChartTests {
    let start = Date(timeIntervalSince1970: 0)

    /// A check `minute` minutes after `start`; no latency means it was down.
    private func check(_ minute: Double, _ latency: Int?) -> Check {
        var check = Check()
        check.id = UUID()
        check.status = latency == nil ? "down" : "up"
        check.latencyMs = latency
        check.createdAt = start.addingTimeInterval(minute * 60)
        return check
    }

    /// In 20 minutes on a 600-wide chart, a minute is 30 points across. The slowest check,
    /// 100 ms, sits 4 points from the top, and 0 ms would sit 4 points from the bottom.
    @Test("A down check or 5 quiet minutes breaks the line, and the slowest check touches the top")
    func lines() {
        let checks = [check(0, 50), check(1, 100), check(2, nil), check(3, 100), check(10, 25), check(11, 50)]
        #expect(LatencyChart.lines(checks, from: start, to: start.addingTimeInterval(20 * 60)) == [
            "0.0,60.0 30.0,4.0",
            "90.0,4.0 90.0,4.0",
            "300.0,88.0 330.0,60.0",
        ])
    }

    @Test("A chart with no answered check draws no line")
    func noAnswer() {
        #expect(LatencyChart.lines([check(0, nil)], from: start, to: start.addingTimeInterval(60)) == [])
    }
}
