import Roost

extension Repo {
    /// Runs `work` in a transaction and rethrows its error as `work` threw it, such as
    /// `ValidationErrors` or a 404. `transaction` wraps it in `SpectroError.transactionFailed`
    /// (FRICTIONS #56).
    func atomically<T: Sendable>(_ work: @escaping @Sendable (any Repo) async throws -> T) async throws -> T {
        do {
            return try await transaction(work)
        } catch let SpectroError.transactionFailed(underlying) {
            throw underlying
        }
    }
}
