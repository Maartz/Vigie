import Crypto
import Foundation
import Roost

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// An organization's Twilio account: it sends the organization's texts, and its token signs
/// the replies Twilio forwards.
struct TwilioAccount: Sendable, Equatable {
    static let api = "https://api.twilio.com/2010-04-01"
    static let tokenLabel = "twilio-token"
    static let timeout: TimeInterval = 10

    let sid: String
    let token: String
    /// The number texts come from, in E.164.
    let from: String

    /// What an organization set up for texts.
    enum Setup: Sendable, Equatable {
        case none
        /// Its token no longer opens: `ROOST_SECRET_KEY_BASE` changed since it was saved.
        case unreadable(sid: String, from: String)
        case ready(TwilioAccount)
    }

    static func setup(of organization: Organization) -> Setup {
        guard let sid = organization.twilioAccountSid, let from = organization.twilioFrom,
              let sealed = organization.twilioAuthTokenSealed else { return .none }
        guard let token = Sealed.open(sealed, label: tokenLabel) else { return .unreadable(sid: sid, from: from) }
        return .ready(TwilioAccount(sid: sid, token: token, from: from))
    }

    /// Why Twilio refused, with its own code and message: never the token.
    struct Failure: Error, CustomStringConvertible {
        enum Kind: Equatable { case refused, unreachable, rejected }
        let kind: Kind
        let description: String
    }

    /// Asks Twilio whether the SID and token work.
    func verify() async throws {
        var request = URLRequest(url: URL(string: "\(Self.api)/Accounts/\(sid).json")!, timeoutInterval: Self.timeout)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        switch response.statusCode {
        case 200..<300: return
        case 401, 403, 404: throw Failure(kind: .refused, description: "Twilio refused this SID and token")
        default: throw Self.failure(data, status: response.statusCode)
        }
    }

    /// Sends a text from the account's number.
    func text(to phone: String, body: String) async throws {
        var request = URLRequest(url: URL(string: "\(Self.api)/Accounts/\(sid)/Messages.json")!, timeoutInterval: Self.timeout)
        request.httpMethod = "POST"
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.form(["To": phone, "From": from, "Body": body]).utf8)
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else { throw Self.failure(data, status: response.statusCode) }
    }

    private var authorization: String {
        "Basic " + Data("\(sid):\(token)".utf8).base64EncodedString()
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await Outbound.transport.send(request)
        } catch {
            throw Failure(kind: .unreachable, description: "Vigie couldn't reach Twilio (\(CheckMonitorJob.failure(error)))")
        }
    }

    private static func failure(_ data: Data, status: Int) -> Failure {
        struct Body: Decodable {
            let code: Int?
            let message: String?
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        let code = body?.code.map { " \($0)" } ?? ""
        return Failure(kind: .rejected, description: "Twilio error\(code): \(body?.message ?? "HTTP \(status)")")
    }

    static func form(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    // MARK: - Signed replies

    /// The `X-Twilio-Signature` of a POST to `url` with `parameters`: the URL followed by
    /// each parameter's name and value, sorted by name, signed with HMAC-SHA1, in base64.
    static func signature(url: String, parameters: [String: String], token: String) -> String {
        let payload = url + parameters.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined()
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(payload.utf8), using: SymmetricKey(data: Data(token.utf8)))
        return Data(mac).base64EncodedString()
    }

    /// Whether `signature` is Twilio's for this request, compared in constant time.
    func signed(_ signature: String, url: String, parameters: [String: String]) -> Bool {
        let expected = Array(Self.signature(url: url, parameters: parameters, token: token).utf8)
        let given = Array(signature.utf8)
        guard expected.count == given.count else { return false }
        return zip(expected, given).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Texts through an organization's Twilio account, kept in `text_messages` as well, for the
/// incident's page and `/dev/texts`.
struct TwilioTexts: TextSender {
    let account: TwilioAccount
    let repo: any Repo

    func send(to phone: String, body: String) async throws {
        try await account.text(to: phone, body: body)
        try await Texts.keep(.outgoing, phone: phone, body: body, in: repo)
    }
}
