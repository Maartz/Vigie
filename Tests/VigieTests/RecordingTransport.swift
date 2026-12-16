import Foundation
import Roost
import Synchronization
@testable import Vigie

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Answers Vigie's outgoing requests without the network, and keeps them to read.
final class RecordingTransport: HTTPTransport {
    private let state = Mutex<(requests: [URLRequest], answer: @Sendable (URLRequest) throws -> (Int, String))>(
        ([], { _ in (200, "") })
    )

    init(_ answer: @escaping @Sendable (URLRequest) throws -> (Int, String) = { _ in (200, "") }) {
        state.withLock { $0.answer = answer }
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = state.withLock { state in
            state.requests.append(request)
            return state.answer
        }
        let (status, body) = try answer(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

/// A queue that refuses every job, to make a job fail halfway.
struct RefusingQueue: RoostJobQueue {
    struct Refused: Error {}
    func push<J: RoostJob>(_: J.Type, parameters _: J.Parameters) async throws { throw Refused() }
}
