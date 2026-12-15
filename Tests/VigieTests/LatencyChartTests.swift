import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Suite("The latency chart")
struct LatencyChartTests {
    @Test("Peaks use five-minute buckets, the upper median uses all answers, and failures break the line")
    func points() async throws {
        try await withTestDatabase(Vigie.self) { repo in
            let owner = try await makeUser("chart@vigie.test", in: repo)
            let monitor = try await makeMonitor("Shop", for: owner, in: repo)
            let start = Date(timeIntervalSince1970: 0)
            _ = try await repo.executeRawQuery("""
                INSERT INTO checks (monitor_id, created_at, status, latency_ms)
                SELECT \(monitor.id), \(start)::timestamptz + seconds * interval '1 second',
                       CASE WHEN ms IS NULL THEN 'down' ELSE 'up' END, ms
                FROM (VALUES (-1,999), (0,10), (60,20), (299,30), (300,40), (330,NULL),
                             (400,50), (600,900), (86400,999)) AS sample(seconds,ms)
                """)
            let chart = try await LatencyHistory.load(
                monitor: monitor.id, organization: monitor.organizationId, reader: owner.id,
                from: repo, until: start.addingTimeInterval(86400)
            )
            #expect(chart.points == "[[0,30],[300000,null],[600000,900]]")
            #expect(chart.count == 7)
            #expect(chart.median == 40)
            #expect(chart.peak == 900)
        }
    }

    @Test("A full day has at most 288 points and the query checks the reader's current membership")
    func scopedHistory() async throws {
        try await withTestDatabase(Vigie.self) { repo in
            let owner = try await makeUser("scope@vigie.test", in: repo)
            let monitor = try await makeMonitor("Shop", for: owner, in: repo)
            let organization = monitor.organizationId
            let membership = try await member(owner, in: repo).membership
            let end = Date(timeIntervalSince1970: 1_800_000_000)
            let empty = try await LatencyHistory.load(
                monitor: monitor.id, organization: organization, reader: owner.id, from: repo, until: end
            )
            #expect(empty.points == "[]")
            #expect(empty.median == nil)
            _ = try await repo.executeRawQuery("""
                INSERT INTO checks (monitor_id, created_at, status, latency_ms)
                SELECT \(monitor.id), \(end)::timestamptz - i * interval '1 minute', 'up', i
                FROM generate_series(1,1440) i
                """)
            let full = try await LatencyHistory.load(
                monitor: monitor.id, organization: organization, reader: owner.id, from: repo, until: end
            )
            let points = try JSONDecoder().decode([[Int]].self, from: Data(full.points.utf8))
            #expect(points.count == 288)
            #expect(points.first == [full.since, 1440])
            #expect(points.last == [full.since + 287 * 300_000, 5])
            #expect(full.median == 721)
            let foreign = try await LatencyHistory.load(
                monitor: monitor.id, organization: UUID(), reader: owner.id, from: repo, until: end
            )
            #expect(foreign.count == 0)
            _ = try await repo.update(Membership.self, id: membership.id, Changes<Membership>().setting(\.deactivatedAt, to: .now))
            let revoked = try await LatencyHistory.load(
                monitor: monitor.id, organization: organization, reader: owner.id, from: repo, until: end
            )
            #expect(revoked.points == "[]")
            #expect(revoked.peak == nil)
        }
    }

    @Test("Moving between cards and closing the modal clears the previous monitor's chart")
    func changeCard() async throws {
        try await withTestDatabase(Vigie.self) { repo in
            let owner = try await makeUser("peek@vigie.test", in: repo)
            let shop = try await makeMonitor("Shop", for: owner, in: repo)
            let blog = try await makeMonitor("Blog", for: owner, in: repo)
            var check = Check()
            check.monitorId = shop.id
            check.status = "up"
            check.latencyMs = 42
            _ = try await repo.insert(check)
            let session = try await connect(
                MonitorsLive(), at: "/monitors?peek=\(shop.id)", as: owner, in: shop.organizationId, repo: repo
            )
            #expect(await session.html.contains("Median 42 ms, peak 42 ms"))
            _ = try await session.handle(.init(name: LiveLocation.paramsEvent, values: ["url": ["/monitors?peek=\(blog.id)"]]))
            #expect(await session.html.contains("No answer yet"))
            #expect(await !session.html.contains("Median 42 ms"))
            _ = try await session.handle(.init(name: "close-modal"))
            #expect(await !session.html.contains("latency-chart"))
            await session.close()
        }
    }
}
