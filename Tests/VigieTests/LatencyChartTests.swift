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

    /// Chart.js reads `[x, y]` pairs: the time in milliseconds, as JavaScript dates count it,
    /// and the latency. A down check's `null` breaks the line.
    @Test("Each check is its time in milliseconds and its latency, null when it was down")
    func points() {
        let checks = [check(0, 50), check(1, 100), check(2, nil)]
        #expect(LatencyChart.points(checks) == "[[0,50],[60000,100],[120000,null]]")
    }

    @Test("No check gives an empty chart")
    func noCheck() {
        #expect(LatencyChart.points([]) == "[]")
    }
}
