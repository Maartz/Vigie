import Roost

/// Escalates an incident nobody took, pushed with its organization's delay. A retry is
/// safe: an incident escalates once, and alerts that fail wait for `RetryMonitorAlertsJob`.
struct EscalateIncidentJob: RoostJob {
    struct Parameters: Codable, Sendable {
        let incidentId: UUID
    }

    static var retryStrategy: RetryStrategy {
        .exponentialJitter(maxAttempts: 5)
    }

    func execute(parameters: Parameters, context: JobContext) async throws {
        try await Escalation.escalate(parameters.incidentId, repo: context.repo(), mailer: context.mailer, jobs: context.queue)
    }
}

/// Each minute, escalates the incidents whose `EscalateIncidentJob` never ran. That job
/// stays the usual path: this one only catches what it missed (`Escalation.sweep`).
struct EscalateOverdueIncidentsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        try await Escalation.sweep(repo: context.repo(), mailer: context.mailer, jobs: context.queue)
    }
}

/// Each minute, posts who is on call to each organization's channel when it changed
/// (`OnCallContext.announceHandoffs`).
struct AnnounceHandoffsJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        try await OnCallContext.announceHandoffs(repo: context.repo(), jobs: context.queue)
    }
}
