import Foundation
import Logging

/// Tells an outside service that Vigie is alive, after each minute's checks went out. If
/// the calls stop, that service warns someone: Vigie can't report its own death.
enum Heartbeat {
    static let timeout: TimeInterval = 5
    private static let logger = Logger(label: "vigie.heartbeat")
    /// The URL to call: `VIGIE_HEARTBEAT_URL`, read once, unless a test says otherwise.
    @TaskLocal static var configured: URL? = url()

    /// The URL from `VIGIE_HEARTBEAT_URL`, if set.
    static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard let value = environment["VIGIE_HEARTBEAT_URL"], !value.isEmpty,
              let url = URL(string: value), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }

    /// Calls `url`. A failure is logged with the host alone, since the path is often the
    /// secret, and stops nothing.
    static func beat(_ url: URL?) async {
        guard let url else { return }
        do {
            let (_, response) = try await Outbound.transport.send(URLRequest(url: url, timeoutInterval: timeout))
            if !(200..<300).contains(response.statusCode) {
                logger.warning("Heartbeat to \(url.host ?? "?") answered \(response.statusCode)")
            }
        } catch {
            logger.warning("Heartbeat to \(url.host ?? "?") failed: \(CheckMonitorJob.failure(error))")
        }
    }
}
