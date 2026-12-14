import Roost

/// The rail's stream: the rail as HTML, when it opens and each time `NowRail.changed(_:)`
/// says an incident of the reader's organization changed. The browser swaps it in, on any
/// page; a live page only updates its own content (FRICTIONS #78).
struct RailController: Controller {
    static let streamPath = "/rail/stream"
    /// A comment keeps a proxy from closing a quiet stream.
    static let keepAlive: Duration = .seconds(25)

    enum Action: String, ControllerAction {
        case stream
    }

    static func action(_ action: Action) -> Plug {
        switch action {
        case .stream: stream
        }
    }

    static func stream(_ conn: Connection) async throws -> Connection {
        let member = try await Member.current(conn)
        let repo = conn.repo()
        let csrfTag = conn.assigns["csrfTag"] as? String ?? ""

        // Changes that come together, as when several monitors go down on one check,
        // read the rail once.
        let (changes, changed) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let subscription = vigiePubSub.subscribe(NowRail.topic(member.organizationId)) { _ in changed.yield() }
        let (events, out) = AsyncStream<ServerSentEvent>.makeStream()

        let reader = Task {
            changed.yield()
            for await _ in changes {
                // A member whose membership ended reads no more of it.
                guard let current = try? await Member.of(member.user, in: member.organizationId, repo: repo),
                      let rail = try? await NowRail.load(for: current, repo: repo) else { break }
                out.yield(ServerSentEvent(event: "rail", data: render(rail, csrfTag: csrfTag)))
            }
            out.finish()
        }
        let pinger = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: keepAlive)
                out.yield(ServerSentEvent(event: "ping", data: ""))
            }
        }
        out.onTermination = { _ in
            vigiePubSub.unsubscribe(subscription)
            changed.finish()
            reader.cancel()
            pinger.cancel()
        }
        return conn.sse(events)
    }

    /// One line: an event's data can't hold a line break (FRICTIONS #79). The browser marks
    /// the ticket of the war room it shows, as the layout does.
    static func render(_ rail: NowRail, csrfTag: String) -> String {
        NowRailView(rail: rail, csrfTag: csrfTag).render()
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }
}
