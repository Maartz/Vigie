import Roost

/// The chart keeps its compact Chart.js input, never a day's Check models.
struct LatencyHistory: Sendable {
    let since: Int
    let points: String
    let count: Int
    let median: Int?
    let peak: Int?

    static let empty = LatencyHistory(since: 0, points: "[]", count: 0, median: nil, peak: nil)

    /// Recheck the reader's access in the same statement as the background read.
    /// A five-minute bucket containing a failed check breaks the line. The header
    /// uses every answer, including successful ones in a partially failed bucket.
    static func load(
        monitor: UUID, organization: UUID, reader: UUID, from repo: any Repo, until end: Date = .now
    ) async throws -> Self {
        let start = end.addingTimeInterval(-24 * 3600)
        let rows = try await repo.executeRawQuery("""
            WITH samples AS (
                SELECT date_bin('5 minutes', c.created_at, \(start)::timestamptz) AS bucket, c.latency_ms
                FROM checks c JOIN monitors m ON m.id = c.monitor_id
                WHERE m.id = \(monitor) AND m.organization_id = \(organization) AND m.kind = 'http'
                  AND c.created_at >= \(start) AND c.created_at < \(end)
                  AND EXISTS (
                      SELECT 1 FROM memberships
                      WHERE organization_id = m.organization_id AND user_id = \(reader) AND deactivated_at IS NULL
                  )
            ), buckets AS (
                SELECT bucket, CASE WHEN count(latency_ms) = count(*) THEN max(latency_ms) END AS peak
                FROM samples GROUP BY bucket
            )
            SELECT count(*), percentile_disc(0.5) WITHIN GROUP (ORDER BY latency_ms DESC), max(latency_ms),
                   (SELECT array_to_json(array_agg(ARRAY[
                       floor(extract(epoch FROM bucket) * 1000)::bigint, peak
                   ] ORDER BY bucket))::text FROM buckets)
            FROM samples
            """)
        // Descending order preserves the previous upper median for an even sample count.
        guard let row = rows.first else { return .empty }
        let (count, median, peak, points) = try row.decode((Int, Int?, Int?, String?).self)
        return Self(since: Int(start.timeIntervalSince1970 * 1000), points: points ?? "[]",
                    count: count, median: median, peak: peak)
    }
}
