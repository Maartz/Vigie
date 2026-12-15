import Roost

#if ESW_ASYNC_ASSIGNMENTS
typealias LatencyLoad = AsyncResult<LatencyHistory>
#else
// The published ESW 1.16 still needs an inline read. Remove with the dependency bump.
enum LatencyLoad: Sendable {
    case loading, success(LatencyHistory), failure(any Error)
}
#endif

extension LivePage {
    /// Only capture the shared client and identifiers. An overridden repository
    /// can own a transaction and must finish its read inside this handler.
    func loadLatency(
        _ field: WritableKeyPath<State, LatencyLoad> & Sendable, for monitor: Monitor?, on conn: Connection
    ) async -> LatencyLoad {
        guard let monitor, !monitor.isHeartbeat, let reader = conn.currentUser(User.self)?.id else {
            return .success(.empty)
        }
        let id = monitor.id
        let organization = monitor.organizationId
        #if ESW_ASYNC_ASSIGNMENTS
        if conn[RepositoryKey.self] == nil, let client = conn[SpectroKey.self] {
            assignAsync(field) {
                try await LatencyHistory.load(monitor: id, organization: organization, reader: reader, from: client.repository())
            }
            return .loading
        }
        #endif
        do {
            return .success(try await LatencyHistory.load(
                monitor: id, organization: organization, reader: reader, from: conn.repo()
            ))
        } catch {
            return .failure(error)
        }
    }
}
