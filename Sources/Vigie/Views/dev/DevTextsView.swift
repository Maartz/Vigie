import Foundation
import Roost

@ESWTemplate("texts.esw")
struct DevTextsView {
    struct Thread {
        let phone: String
        let texts: [TextMessage]
    }

    let threads: [Thread]

    init(texts: [TextMessage]) {
        threads = Dictionary(grouping: texts, by: \.phone)
            .map { Thread(phone: $0.key, texts: $0.value.sorted { $0.createdAt < $1.createdAt }) }
            .sorted { ($0.texts.last?.createdAt ?? .distantPast) > ($1.texts.last?.createdAt ?? .distantPast) }
    }

    static func anchor(_ phone: String) -> String {
        "to-" + phone.filter(\.isNumber)
    }

    func anchor(_ thread: Thread) -> String {
        Self.anchor(thread.phone)
    }

    func side(_ text: TextMessage) -> String {
        text.direction == .outgoing ? "from-vigie" : "from-phone"
    }

    func time(_ text: TextMessage) -> String {
        UTC.minute(text.createdAt) + " UTC"
    }

    func iso(_ text: TextMessage) -> String {
        text.createdAt.formatted(.iso8601)
    }
}
