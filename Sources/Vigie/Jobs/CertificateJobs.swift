import Roost

/// Every minute: queues a read for each certificate that's due.
struct CheckAllCertificatesJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        for monitor in try await CertificatesContext(context).due(at: .now) {
            try await context.queue.push(CheckCertificateJob.self, parameters: .init(monitorID: monitor.id))
        }
    }
}

/// Reads one monitor's certificate with a TLS handshake.
struct CheckCertificateJob: RoostJob {
    struct Parameters: Codable, Sendable {
        let monitorID: UUID
    }

    static var timeout: Duration {
        .seconds(20)
    }

    func execute(parameters: Parameters, context: JobContext) async throws {
        let certificates = CertificatesContext(context)
        guard let monitor = try await certificates.repo.get(Monitor.self, id: parameters.monitorID),
              let endpoint = monitor.tlsEndpoint else { return }
        let expiry = try? await Certificates.expiry(host: endpoint.host, port: endpoint.port)
        try await certificates.record(expiry, for: monitor)
    }
}
