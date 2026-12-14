import Roost

/// Mails one status update to one subscriber. A subscriber who left meanwhile gets nothing.
struct SendStatusMailJob: RoostJob {
    struct Parameters: Codable, Sendable {
        let updateId: UUID
        let subscriptionId: UUID
    }

    static var retryStrategy: RetryStrategy {
        .exponentialJitter(maxAttempts: 5)
    }

    func execute(parameters: Parameters, context: JobContext) async throws {
        let repo = context.repo()
        guard let update = try await repo.get(StatusUpdate.self, id: parameters.updateId),
              let subscriber = try await repo.get(StatusSubscription.self, id: parameters.subscriptionId),
              subscriber.isConfirmed
        else { return }
        try await StatusPage.mail(update, to: subscriber, repo: repo, mailer: context.mailer)
    }
}
