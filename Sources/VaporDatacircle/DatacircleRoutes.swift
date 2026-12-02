import Vapor

/// Four routes that answer the API's calls from the app's own address:
/// `try app.grouped("datacircle").register(collection: DatacircleRoutes())` serves `GET /datacircle/apis`,
/// `/datacircle/apis/:slug/best`, `/datacircle/plans` and `/datacircle/providers/:slug`.
///
/// Each answers with the API's JSON as it came, in the API's status: a refusal in its own words (a 404 for an unknown
/// API lists every slug, a 429 keeps its Retry-After), 502 when the API failed or could not be reached, 504 past the
/// timeout. Each passes on its call's own query parameters and no others. Vapor answers HEAD on them too.
public struct DatacircleRoutes: RouteCollection {
    public init() {}

    public func boot(routes: any RoutesBuilder) throws {
        routes.get("apis") { req in
            try await Self.answer(req, ["apis"], keys: [])
        }
        routes.get("apis", ":slug", "best") { req in
            try await Self.answer(req, ["apis", req.parameters.get("slug") ?? "", "best"], keys: ["limit"])
        }
        routes.get("plans") { req in
            try await Self.answer(req, ["plans"], keys: ["api", "query", "sort", "limit", "offset"])
        }
        routes.get("providers", ":slug") { req in
            try await Self.answer(req, ["providers", req.parameters.get("slug") ?? ""], keys: ["plans"])
        }
    }

    static func answer(_ req: Request, _ segments: [String], keys: [String]) async throws -> Response {
        let query = keys.compactMap { key in
            (try? req.query.get(String.self, at: key)).flatMap { $0.isEmpty ? nil : (key, $0) }
        }
        var headers: HTTPHeaders = ["Content-Type": "application/json; charset=utf-8"]
        do {
            let answer = try await req.datacircle.answer(segments, query)
            if answer.status == .ok, answer.isJSON {
                return Response(status: .ok, headers: headers, body: .init(buffer: answer.body))
            }
            throw answer.error
        } catch let error as DatacircleError {
            headers.add(contentsOf: error.headers)
            return Response(status: error.status, headers: headers, body: .init(buffer: error.json))
        }
    }
}
