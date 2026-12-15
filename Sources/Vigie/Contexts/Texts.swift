import Foundation
import Roost

protocol TextSender: Sendable {
    func send(to phone: String, body: String) async throws
}

struct OutboxTexts: TextSender {
    let repo: any Repo

    func send(to phone: String, body: String) async throws {
        try await Texts.keep(.outgoing, phone: phone, body: body, in: repo)
    }
}

enum Texts {
    static func sender(repo: any Repo) -> any TextSender {
        OutboxTexts(repo: repo)
    }

    @discardableResult
    static func keep(_ direction: TextMessage.Direction, phone: String, body: String, in repo: any Repo) async throws -> TextMessage {
        var text = TextMessage()
        text.direction = direction
        text.phone = phone
        text.body = body

        return try await repo.insert(text)
    }

    static func ascii(_ text: String) -> String {
        var result = ""
        for char in text.folding(options: .diacriticInsensitive, locale: nil) {
            if let replacement = replacements[char] {
                result += replacement
            } else if char.isASCII {
                result.append(char)
            } else {
                result += "?"
            }
        }

        return result
    }

    private static let replacements: [Character: String] = [
        "\u{2018}": "'", "\u{2019}": "'", "\u{201C}": "\"", "\u{201D}": "\"",
        "\u{2013}": "-", "\u{2014}": "-", "\u{2026}": "...", "\u{00A0}": " ",
    ]
}
