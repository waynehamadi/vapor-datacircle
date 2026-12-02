import Foundation
import NIOCore
import Vapor

/// A client of Datacircle's open API, https://api.datacircle.dev/v1, on Vapor's own HTTP client. No key, no account.
///
/// `app.datacircle` makes its calls on `app.client`, `req.datacircle` on `req.client`.
public struct Datacircle: Sendable {
    /// The API's address.
    public static let baseURL = "https://api.datacircle.dev/v1"

    /// Where the calls go and how long they may take.
    public struct Configuration: Sendable {
        /// The API's address, https://api.datacircle.dev/v1 by default.
        public var baseURL: String
        /// How long a call may take, its one wait on a 429 included. 60 seconds by default, `nil` for no bound.
        public var timeout: TimeAmount?

        public init(baseURL: String = Datacircle.baseURL, timeout: TimeAmount? = .seconds(60)) {
            self.baseURL = baseURL
            self.timeout = timeout
        }
    }

    /// The HTTP client the calls go through.
    public let client: any Client
    /// Where the calls go and how long they may take.
    public var configuration: Configuration

    public init(client: any Client, configuration: Configuration = .init()) {
        self.client = client
        self.configuration = configuration
    }

    /// Every API on Datacircle, in the sheet's order: `GET /apis`.
    public func listAPIs() async throws -> [API] {
        try await self.decode([API].self, ["apis"], [])
    }

    /// One API's plans, best first by score: `GET /apis/{slug}/best`. `limit` is 1 to 50, 10 when `nil`.
    public func bestPlans(_ slug: String, limit: Int? = nil) async throws -> BestPlans {
        try await self.decode(BestPlans.self, ["apis", slug, "best"], [("limit", limit.map(String.init))])
    }

    /// Plans on every API or on one, whose provider or plan name holds every word of `query`: `GET /plans`.
    /// `api` is an API's name or slug. `limit` is 1 to 50, 10 when `nil`.
    public func searchPlans(
        api: String? = nil,
        query: String? = nil,
        sort: Sort? = nil,
        limit: Int? = nil,
        offset: Int? = nil
    ) async throws -> PlanSearch {
        try await self.decode(PlanSearch.self, ["plans"], [
            ("api", api), ("query", query), ("sort", sort?.rawValue),
            ("limit", limit.map(String.init)), ("offset", offset.map(String.init)),
        ])
    }

    /// The APIs a provider sells and its rank on each: `GET /providers/{slug}`.
    public func provider(_ slug: String, plans: ProviderPlans = .all) async throws -> Provider {
        try await self.decode(Provider.self, ["providers", slug], [("plans", plans == .all ? nil : plans.rawValue)])
    }

    /// Any call's answer as the API gave it, unpacked, as `raw("/apis/email-finder/best", ["limit": "3"])`.
    /// A refused call throws, as the other calls do.
    public func raw(_ path: String, _ query: [String: String] = [:]) async throws -> ByteBuffer {
        let segments = path.split(separator: "/").map(String.init)
        return try await self.fetch(segments, query.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    // MARK: - The calls

    private func decode<T: Decodable>(_ type: T.Type, _ segments: [String], _ query: [(String, String?)]) async throws -> T {
        let body = try await self.fetch(segments, query.compactMap { key, value in
            value.flatMap { $0.isEmpty ? nil : (key, $0) }
        })
        do {
            return try JSONDecoder().decode(T.self, from: Data(body.readableBytesView))
        } catch {
            throw DatacircleError.badGateway("datacircle: the API's answer is not what its spec says: \(error)", apiStatus: .ok)
        }
    }

    /// The API's answer to one call, unpacked: its body on a 200, a thrown `DatacircleError` on anything else.
    func fetch(_ segments: [String], _ query: [(String, String)]) async throws -> ByteBuffer {
        let answer = try await self.answer(segments, query)
        if answer.status == .ok, answer.isJSON {
            return answer.body
        }
        throw answer.error
    }

    /// The API's answer to one call as it came, unpacked, after one wait on a 429 that ends before the timeout.
    /// Throws only when no answer came: the API down (502) or past the timeout (504).
    func answer(_ segments: [String], _ query: [(String, String)]) async throws -> Answer {
        let url = try self.url(segments, query)
        let deadline = self.configuration.timeout.map { NIODeadline.now() + $0 }
        var waited = false
        while true {
            let response: ClientResponse
            do {
                response = try await self.client.send(ClientRequest(
                    method: .GET,
                    url: url,
                    headers: [
                        "Accept": "application/json",
                        "Accept-Encoding": "gzip",
                        "User-Agent": "vapor-datacircle/\(Datacircle.version)",
                    ],
                    body: nil,
                    timeout: deadline.map { $0 - .now() }
                )).get()
            } catch {
                throw DatacircleError.unreachable(error, timeout: self.configuration.timeout, deadline: deadline)
            }
            let answer = Answer(
                status: response.status,
                body: try Gzip.unpack(response.body ?? ByteBuffer()),
                retryAfter: response.headers.first(name: "Retry-After")
            )
            if answer.status == .tooManyRequests, !waited {
                let wait = Self.wait(answer.retryAfter)
                if deadline.map({ NIODeadline.now() + wait < $0 }) ?? true {
                    waited = true
                    try await Task.sleep(nanoseconds: UInt64(wait.nanoseconds))
                    continue
                }
            }
            return answer
        }
    }

    private func url(_ segments: [String], _ query: [(String, String)]) throws -> URI {
        let base = self.configuration.baseURL.hasSuffix("/")
            ? String(self.configuration.baseURL.dropLast()) : self.configuration.baseURL
        var path = Set(":@!$&'()*+,;=-._~").union("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        path.remove("/")
        let allowed = CharacterSet(charactersIn: String(path))
        var url = base
        for segment in segments {
            url += "/" + (segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment)
        }
        if !query.isEmpty {
            var value = allowed
            value.remove(charactersIn: "&=+;")
            url += "?" + query.map { key, word in
                "\(key)=\(word.addingPercentEncoding(withAllowedCharacters: value) ?? word)"
            }.joined(separator: "&")
        }
        guard URL(string: url)?.host != nil else {
            throw DatacircleError.badGateway("datacircle: \(url) is no URL", apiStatus: nil)
        }
        return URI(string: url)
    }

    /// The wait a 429's Retry-After asks: 1 to 60 seconds, 60 when it says no number in that range.
    static func wait(_ retryAfter: String?) -> TimeAmount {
        let seconds = retryAfter.flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }.flatMap { 1...60 ~= $0 ? $0 : nil }
        return .seconds(seconds ?? 60)
    }

    /// The package's version, sent in its User-Agent.
    public static let version = "0.1.0"
}

/// One answer of the API, its body unpacked.
struct Answer: Sendable {
    var status: HTTPResponseStatus
    var body: ByteBuffer
    var retryAfter: String?

    /// Whether the body starts as a JSON object or array does: the API answers no other kind.
    var isJSON: Bool {
        self.body.readableBytesView.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }.map { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") } ?? false
    }

    /// The error a handler throws for it: the API's status and words on a 4xx, 502 on anything else.
    var error: DatacircleError {
        if (400..<500).contains(self.status.code) {
            return .refused(self.status, body: self.body, retryAfter: self.retryAfter)
        }
        let reason = self.status == .ok
            ? "datacircle: the API answered 200 with no JSON"
            : "datacircle: the API answered \(self.status.code) \(self.status.reasonPhrase)"
        return .badGateway(reason.trimmingCharacters(in: .whitespaces), apiStatus: self.status)
    }
}
