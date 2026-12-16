import Roost

/// The REST API under /api/v1: JSON in and out, a bearer token per request, and no
/// cookies. A token reads its organization's monitors and incidents; a write token also
/// schedules and ends maintenance windows, from a deploy script say.
enum API {
    static let prefix = "/api/"
    /// Requests a token makes per minute.
    static let requestsPerMinute = 60

    /// Whether `conn` is an API request.
    static func covers(_ conn: Connection) -> Bool {
        (conn.request.path ?? "").hasPrefix(prefix)
    }

    /// The JSON the API writes: snake_case keys, ISO 8601 dates.
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = Roost.env == .dev ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// What every error says: `{"error": "…"}`, with the fields at fault for a 422.
    struct Failure: Encodable, Sendable {
        let error: String
        var fields: [String: [String]]? = nil
    }

    // MARK: - Plugs

    /// The browser's plugs, as `browserPlugs()` sets them, without CSRF for the API: its
    /// clients send a token, and the API reads no cookie. An API request also asks for
    /// JSON, so that Roost's errors, 404 and 429 included, come back as JSON even from
    /// curl, whose `Accept: */*` would get the HTML page.
    static func browserPlugs() -> [Plug] {
        let csrf = roost_csrfProtection()
        // Twilio's webhooks carry its signature instead, which their controller checks.
        let protect: Plug = { conn in
            covers(conn) || (conn.request.path ?? "").hasPrefix(TwilioController.prefix) ? conn : try await csrf(conn)
        }
        let json: Plug = { conn in
            guard covers(conn) else { return conn }
            var copy = conn
            copy.request.headerFields[.accept] = "application/json"
            return copy
        }
        return [json, bodyParser(.init(maxBodySize: 1 << 20)), roost_methodOverride(), flashPlug(), protect]
    }

    /// Authenticates the bearer token: 401 without one that works. The session, if the
    /// request carries one, doesn't count.
    static func authenticate() -> Plug {
        { conn in
            guard let secret = conn.bearerToken,
                  let client = try await OrganizationsContext.authenticate(secret, repo: conn.repo())
            else {
                let given = conn.bearerToken != nil
                var refused = try conn.json(
                    status: .unauthorized, value: Failure(error: given ? "This token doesn't work: revoked, or its admin left" : "Send a token: Authorization: Bearer vig_…"),
                    encoder: encoder
                )
                refused.response.headerFields[HTTPField.Name("WWW-Authenticate")!] =
                    #"Bearer realm="Vigie""# + (given ? #", error="invalid_token""# : "")
                return refused
            }
            return conn.assign(ClientKey.self, value: client)
        }
    }

    /// 60 requests a minute per token, counted in the app's store.
    static func limit() -> Plug {
        rateLimit(
            max: requestsPerMinute, windowSeconds: 60, by: .custom { $0[ClientKey.self]?.token.id.uuidString },
            message: "Slow down: a token makes 60 requests a minute at most", name: "api"
        )
    }

    struct ClientKey: AssignKey {
        typealias Value = OrganizationsContext.Client
    }
}

extension Connection {
    /// The API client the token authenticated. Only the API's routes have one.
    var apiClient: OrganizationsContext.Client {
        get throws {
            guard let client = self[API.ClientKey.self] else {
                throw NexusHTTPError(.unauthorized, message: "Send a token")
            }
            return client
        }
    }

    /// `value` as the API writes it.
    func api<T: Encodable & Sendable>(_ value: T, status: HTTPResponse.Status = .ok) throws -> Connection {
        try json(status: status, value: value, encoder: API.encoder)
    }

    /// Runs an API action, and writes its refusals as the API's JSON errors, with their
    /// message: Roost's own JSON errors keep only the status's name outside development.
    func api(_ action: () async throws -> Connection) async throws -> Connection {
        do {
            return try await action()
        } catch let errors as ValidationErrors {
            let message = (errors.modelErrors + errors.fieldErrors.sorted { $0.key < $1.key }.flatMap(\.value)).joined(separator: ". ")
            return try api(
                API.Failure(error: message, fields: errors.fieldErrors.isEmpty ? nil : errors.fieldErrors),
                status: .unprocessableContent
            )
        } catch let error as NexusHTTPError {
            return try api(API.Failure(error: error.message.isEmpty ? "\(error.status.code)" : error.message), status: error.status)
        }
    }
}
