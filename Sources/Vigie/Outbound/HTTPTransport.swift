import Foundation
import Roost

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Sends Vigie's own requests to other services: the heartbeat, Twilio. Tests swap it for
/// one that records the requests, so they never leave the machine.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// In tests, unless a test brings its own: no request leaves the machine.
struct OfflineTransport: HTTPTransport {
    func send(_: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

enum Outbound {
    /// The transport in use: URLSession, or nothing in tests unless a test says otherwise.
    @TaskLocal static var transport: any HTTPTransport = Roost.env == .test ? OfflineTransport() : URLSessionTransport()
}
