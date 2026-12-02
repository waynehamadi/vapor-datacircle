import Foundation
import Vapor
import VaporDatacircle

/// A stand-in of the API on 127.0.0.1: the spec's answers, gzip only when asked, and the failures a client meets.
final class StandIn: @unchecked Sendable {
    let app: Application
    private let lock = NSLock()
    private var seen: [(url: String, acceptEncoding: String?, userAgent: String?)] = []
    private var busy = 0

    var port: Int { self.app.http.server.shared.localAddress?.port ?? 0 }
    var baseURL: String { "http://127.0.0.1:\(self.port)/v1" }

    /// Every URL asked, in order, with its Accept-Encoding and User-Agent.
    var requests: [(url: String, acceptEncoding: String?, userAgent: String?)] {
        self.lock.withLock { self.seen }
    }

    static func start() async throws -> StandIn {
        let app = try await Application.make(.testing)
        app.http.server.configuration.responseCompression = .enabled
        let standIn = StandIn(app: app)
        standIn.routes()
        try await app.server.start(address: .hostname("127.0.0.1", port: 0))
        return standIn
    }

    private init(app: Application) {
        self.app = app
    }

    func stop() async throws {
        await self.app.server.shutdown()
        try await self.app.asyncShutdown()
    }

    static let plan = #"{"provider": "GetProspect", "api": "Employee email", "plan": "Growth 50k", "rank": 1, "score": 84.2, "perThousand": 7.98, "notFoundPerThousand": 0, "billing": "monthly", "pay": 399, "currency": "USD", "website": "https://getprospect.com", "pricingPage": "https://getprospect.com/pricing", "page": "https://datacircle.dev/email-finder-api-pricing/getprospect-growth-50k", "fields": ["email", "status"], "perSecond": null, "topUp": false}"#
    static let unscored = #"{"provider": "Free Finder", "api": "Employee email", "plan": "Free", "rank": null, "score": null, "perThousand": null, "billing": "free", "pay": null, "currency": "USD", "website": "", "pricingPage": "", "page": "https://datacircle.dev/x"}"#
    static let apis = #"[{"api": "Employee email", "slug": "email-finder", "plans": 5483, "providers": 212, "sheetPage": "https://datacircle.dev/email-finder-api-pricing", "bestPage": "https://datacircle.dev/best-email-finder-api", "best": {"provider": "GetProspect", "plan": "Growth 50k", "score": 84.2, "perThousand": 7.98}}, {"api": "Kick clip", "slug": "kick-clip", "plans": 1, "providers": 1, "sheetPage": "https://datacircle.dev/kick-clip-api-pricing", "bestPage": null, "best": null}]"#

    private func json(_ status: HTTPResponseStatus, _ body: String, _ headers: HTTPHeaders = [:]) -> Response {
        var headers = headers
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        return Response(status: status, headers: headers, body: .init(string: body))
    }

    private func routes() {
        self.app.middleware.use(Recorder(standIn: self), at: .beginning)
        let v1 = self.app.grouped("v1")
        v1.get("apis") { _ in self.json(.ok, Self.apis) }
        v1.get("apis", ":slug", "best") { req in
            let slug = req.parameters.get("slug") ?? ""
            if let limit = req.query[Int.self, at: "limit"], !(1...50).contains(limit) {
                return self.json(.badRequest, #"{"error": "limit must be 1 or more and 50 or less, not \#(limit)"}"#)
            }
            guard slug == "email-finder" else {
                return self.json(.notFound, #"{"error": "no API has the slug \#(slug)", "slugs": ["email-finder", "kick-clip"]}"#)
            }
            return self.json(.ok, #"{"api": "Employee email", "slug": "email-finder", "sheetPage": "https://datacircle.dev/email-finder-api-pricing", "bestPage": "https://datacircle.dev/best-email-finder-api", "total": 5483, "plans": [\#(Self.plan)]}"#)
        }
        v1.get("plans") { req async throws -> Response in
            switch req.query[String.self, at: "query"] {
            case "slow":
                try await Task.sleep(nanoseconds: 3_000_000_000)
            case "boom":
                return self.json(.internalServerError, #"{"error": "boom"}"#)
            case "html":
                return Response(status: .ok, headers: ["Content-Type": "text/html"], body: .init(string: "<html>down</html>"))
            case "busy":
                let first = self.lock.withLock { self.busy += 1; return self.busy == 1 }
                if first {
                    return self.json(.tooManyRequests, #"{"error": "more than 60 calls in a minute"}"#, ["Retry-After": "1"])
                }
            case "busy-long":
                return self.json(.tooManyRequests, #"{"error": "more than 60 calls in a minute"}"#, ["Retry-After": "30"])
            default:
                break
            }
            let api = req.query[String.self, at: "api"]
            let pages = api == nil ? "" : #""sheetPage": "https://datacircle.dev/email-finder-api-pricing", "bestPage": null, "#
            let plans = Array(repeating: Self.plan, count: 40).joined(separator: ", ")
            return self.json(.ok, #"{"total": 5483, "offset": \#(req.query[Int.self, at: "offset"] ?? 0), \#(pages)"plans": [\#(plans), \#(Self.unscored)]}"#)
        }
        v1.get("providers", ":slug") { req in
            let slug = req.parameters.get("slug") ?? ""
            guard slug == "getprospect" else {
                return self.json(.notFound, #"{"error": "no provider has the slug \#(slug)"}"#)
            }
            let plans = req.query[String.self, at: "plans"] == "none" ? "" : #", "plans": [\#(Self.plan)]"#
            return self.json(.ok, #"{"provider": "GetProspect", "slug": "getprospect", "website": "https://getprospect.com", "apis": [{"api": "Employee email", "slug": "email-finder", "rank": 1, "sheetPage": "https://datacircle.dev/email-finder-api-pricing", "bestPage": "https://datacircle.dev/best-email-finder-api", "planCount": 3\#(plans)}]}"#)
        }
    }

    private struct Recorder: AsyncMiddleware {
        let standIn: StandIn

        func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
            self.standIn.lock.withLock {
                self.standIn.seen.append((request.url.string, request.headers.first(name: "Accept-Encoding"), request.headers.first(name: "User-Agent")))
            }
            return try await next.respond(to: request)
        }
    }
}
