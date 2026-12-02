import Foundation
import NIOCore
import Vapor

/// A call that gave no data. Thrown from a handler, Vapor answers in its status with its reason: the API's own
/// status and words on a refusal (a 404 for an unknown slug, a 400, a 429 with its Retry-After), 502 when the API
/// failed or could not be reached, 504 past the timeout.
public struct DatacircleError: AbortError, DebuggableError, Sendable {
    /// The status a handler answers: the API's on a refusal, else 502 or 504.
    public let status: HTTPResponseStatus
    /// The API's own status, `nil` when no answer came.
    public let apiStatus: HTTPResponseStatus?
    /// The API's words on a refusal, else what went wrong.
    public let reason: String
    /// The API's answer on a refusal, as it came: a 404 for an unknown API also lists every slug.
    public let body: ByteBuffer?
    /// A 429's Retry-After, in seconds.
    public let retryAfter: String?

    public var headers: HTTPHeaders {
        self.retryAfter.map { ["Retry-After": $0] } ?? [:]
    }

    public var identifier: String {
        "datacircle.\(self.status.code)"
    }

    /// Whether no answer came before the timeout.
    public var isTimeout: Bool {
        self.status == .gatewayTimeout
    }

    /// The answer the routes give for it: the API's own JSON on a refusal, `{"error": reason}` else.
    public var json: ByteBuffer {
        if let body, body.readableBytesView.first == UInt8(ascii: "{") {
            return body
        }
        let words = (try? JSONEncoder().encode(["error": self.reason])) ?? Data(#"{"error": "datacircle"}"#.utf8)
        return ByteBuffer(bytes: words)
    }

    static func refused(_ status: HTTPResponseStatus, body: ByteBuffer, retryAfter: String?) -> Self {
        struct Words: Decodable { let error: String? }
        let words = (try? JSONDecoder().decode(Words.self, from: Data(body.readableBytesView)))?.error
        return .init(
            status: status,
            apiStatus: status,
            reason: words.flatMap { $0.isEmpty ? nil : $0 } ?? "\(status.code) \(status.reasonPhrase)",
            body: body,
            retryAfter: status == .tooManyRequests ? retryAfter : nil
        )
    }

    static func badGateway(_ reason: String, apiStatus: HTTPResponseStatus?) -> Self {
        .init(status: .badGateway, apiStatus: apiStatus, reason: reason, body: nil, retryAfter: nil)
    }

    /// A call that got no answer: past its deadline a 504, else a 502 that says why.
    static func unreachable(_ error: any Error, timeout: TimeAmount?, deadline: NIODeadline?) -> Self {
        if let error = error as? DatacircleError {
            return error
        }
        let late = deadline.map { NIODeadline.now() >= $0 } ?? false
            || (error as? HTTPClientError).map { [.deadlineExceeded, .readTimeout].contains($0) } ?? false
        if late {
            let seconds = timeout.map { " in \(Double($0.nanoseconds) / 1e9) s" } ?? ""
            return .init(status: .gatewayTimeout, apiStatus: nil, reason: "datacircle: no answer\(seconds)", body: nil, retryAfter: nil)
        }
        return .badGateway("datacircle: the API could not be reached: \(error)", apiStatus: nil)
    }
}
