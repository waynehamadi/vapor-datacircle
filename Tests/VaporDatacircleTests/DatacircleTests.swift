import NIOCore
import Vapor
import VaporDatacircle
import XCTVapor

/// An app whose `app.datacircle` calls a stand-in of the API on 127.0.0.1.
func withStandIn(
    timeout: TimeAmount? = .seconds(20),
    _ test: (Application, StandIn) async throws -> Void
) async throws {
    let standIn = try await StandIn.start()
    let app = try await Application.make(.testing)
    app.datacircle.configuration.baseURL = standIn.baseURL
    app.datacircle.configuration.timeout = timeout
    do {
        try await test(app, standIn)
    } catch {
        try await app.asyncShutdown()
        try await standIn.stop()
        throw error
    }
    try await app.asyncShutdown()
    try await standIn.stop()
}

final class DatacircleTests: XCTestCase {
    func testCallsGiveTypedAnswersAndAskGzip() async throws {
        try await withStandIn { app, standIn in
            let apis = try await app.datacircle.listAPIs()
            XCTAssertEqual(apis.map(\.slug), ["email-finder", "kick-clip"])
            XCTAssertEqual(apis[0].plans, 5483)
            XCTAssertEqual(apis[0].best?.provider, "GetProspect")
            XCTAssertEqual(apis[0].best?.score, 84.2)
            XCTAssertNil(apis[1].best)
            XCTAssertNil(apis[1].bestPage)

            let best = try await app.datacircle.bestPlans("email-finder", limit: 3)
            XCTAssertEqual(best.api, "Employee email")
            XCTAssertEqual(best.total, 5483)
            XCTAssertEqual(best.plans.first?.provider, "GetProspect")
            XCTAssertEqual(best.plans.first?.rank, 1)
            XCTAssertEqual(best.plans.first?.perThousand, 7.98)
            XCTAssertEqual(best.plans.first?.raw["fields"], .array([.string("email"), .string("status")]))

            let search = try await app.datacircle.searchPlans(api: "email-finder", query: "a+b c&d", sort: .price, limit: 5, offset: 2)
            XCTAssertEqual(search.offset, 2)
            XCTAssertEqual(search.plans.count, 41)
            XCTAssertNil(search.plans.last?.rank)
            XCTAssertNil(search.plans.last?.score)
            XCTAssertEqual(search.plans.last?.billing, "free")
            XCTAssertEqual(search.sheetPage, "https://datacircle.dev/email-finder-api-pricing")

            let every = try await app.datacircle.searchPlans()
            XCTAssertNil(every.sheetPage)
            _ = try await app.datacircle.searchPlans(api: "", query: "")

            let provider = try await app.datacircle.provider("getprospect", plans: .best)
            XCTAssertEqual(provider.apis.first?.planCount, 3)
            XCTAssertEqual(provider.apis.first?.rank, 1)
            let bare = try await app.datacircle.provider("getprospect", plans: .none)
            XCTAssertEqual(bare.apis.first?.plans.count, 0)
            _ = try await app.datacircle.provider("getprospect")

            let raw = try await app.datacircle.raw("/apis/email-finder/best", ["limit": "3"])
            XCTAssertEqual(raw.getString(at: raw.readerIndex, length: 1), "{")

            XCTAssertEqual(standIn.requests.map(\.url), [
                "/v1/apis",
                "/v1/apis/email-finder/best?limit=3",
                "/v1/plans?api=email-finder&query=a%2Bb%20c%26d&sort=price&limit=5&offset=2",
                "/v1/plans",
                "/v1/plans",
                "/v1/providers/getprospect?plans=best",
                "/v1/providers/getprospect?plans=none",
                "/v1/providers/getprospect",
                "/v1/apis/email-finder/best?limit=3",
            ])
            XCTAssertEqual(Set(standIn.requests.map(\.acceptEncoding)), ["gzip"])
            XCTAssertEqual(Set(standIn.requests.map(\.userAgent)), ["vapor-datacircle/\(Datacircle.version)"])

            // The stand-in packs what it is asked to pack, so the calls above unpacked gzip.
            let packed = try await app.client.get(URI(string: standIn.baseURL + "/plans"), headers: ["Accept-Encoding": "gzip"])
            XCTAssertEqual(packed.headers.first(name: "Content-Encoding"), "gzip")
            XCTAssertEqual(packed.body?.readableBytesView.prefix(2).map { $0 }, [0x1F, 0x8B])
        }
    }

    func testAClientThatUnpacksItself() async throws {
        try await withStandIn { app, _ in
            app.http.client.configuration.decompression = .enabled(limit: .none)
            let search = try await app.datacircle.searchPlans()
            XCTAssertEqual(search.plans.count, 41)
        }
    }

    func testRefusalsInTheAPIsStatusAndWords() async throws {
        try await withStandIn { app, _ in
            await XCTAssertThrowsDatacircle(try await app.datacircle.bestPlans("nope"), .notFound, "no API has the slug nope") {
                XCTAssertTrue($0.body?.getString(at: 0, length: $0.body!.readableBytes)?.contains("\"slugs\"") ?? false)
            }
            await XCTAssertThrowsDatacircle(try await app.datacircle.bestPlans("email-finder", limit: 99), .badRequest, "limit must be 1 or more and 50 or less, not 99")
            await XCTAssertThrowsDatacircle(try await app.datacircle.provider("nope"), .notFound, "no provider has the slug nope")
            await XCTAssertThrowsDatacircle(try await app.datacircle.searchPlans(query: "boom"), .badGateway, "datacircle: the API answered 500 Internal Server Error") {
                XCTAssertEqual($0.apiStatus, .internalServerError)
            }
            await XCTAssertThrowsDatacircle(try await app.datacircle.searchPlans(query: "html"), .badGateway, "datacircle: the API answered 200 with no JSON")
        }
    }

    func testOneWaitOnA429() async throws {
        try await withStandIn(timeout: .seconds(5)) { app, standIn in
            let start = Date()
            let search = try await app.datacircle.searchPlans(query: "busy")
            XCTAssertEqual(search.total, 5483)
            XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 1)
            XCTAssertEqual(standIn.requests.count, 2)

            // A wait past the timeout is no wait: the 429 comes back with its Retry-After.
            let late = Date()
            await XCTAssertThrowsDatacircle(try await app.datacircle.searchPlans(query: "busy-long"), .tooManyRequests, "more than 60 calls in a minute") {
                XCTAssertEqual($0.retryAfter, "30")
                XCTAssertEqual($0.headers.first(name: "Retry-After"), "30")
            }
            XCTAssertLessThan(Date().timeIntervalSince(late), 2)
        }
    }

    func testTimeoutAndTheAPIDown() async throws {
        try await withStandIn(timeout: .seconds(1)) { app, _ in
            await XCTAssertThrowsDatacircle(try await app.datacircle.searchPlans(query: "slow"), .gatewayTimeout, "datacircle: no answer in 1.0 s") {
                XCTAssertTrue($0.isTimeout)
            }
        }
        let app = try await Application.make(.testing)
        app.http.client.configuration.timeout.connect = .milliseconds(500)
        app.datacircle.configuration.baseURL = "http://127.0.0.1:9/v1"
        await XCTAssertThrowsDatacircle(try await app.datacircle.listAPIs(), .badGateway, nil) {
            XCTAssertTrue($0.reason.hasPrefix("datacircle: the API could not be reached: "), $0.reason)
            XCTAssertNil($0.apiStatus)
        }
        app.datacircle.configuration.baseURL = "no url"
        await XCTAssertThrowsDatacircle(try await app.datacircle.listAPIs(), .badGateway, "datacircle: no url/apis is no URL")
        try await app.asyncShutdown()
    }

    func testRoutesAnswerAsTheAPI() async throws {
        try await withStandIn(timeout: .seconds(5)) { app, standIn in
            try app.grouped("datacircle").register(collection: DatacircleRoutes())

            try await app.test(.GET, "/datacircle/apis") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.contentType?.subType, "json")
                XCTAssertEqual(res.body.string, StandIn.apis)
            }
            try await app.test(.GET, "/datacircle/apis/email-finder/best?limit=3&nope=1") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"Growth 50k\""))
            }
            try await app.test(.GET, "/datacircle/apis/nope/best") { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.body.string, #"{"error": "no API has the slug nope", "slugs": ["email-finder", "kick-clip"]}"#)
            }
            try await app.test(.GET, "/datacircle/apis/a%20b%2Fc/best") { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            try await app.test(.GET, "/datacircle/plans?api=email-finder&query=a%2Bb&sort=price&limit=5&offset=1&other=2") { res async in
                XCTAssertEqual(res.status, .ok)
            }
            try await app.test(.GET, "/datacircle/plans?query=busy-long") { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
                XCTAssertEqual(res.headers.first(name: "Retry-After"), "30")
                XCTAssertEqual(res.body.string, #"{"error": "more than 60 calls in a minute"}"#)
            }
            try await app.test(.GET, "/datacircle/plans?query=boom") { res async in
                XCTAssertEqual(res.status, .badGateway)
                XCTAssertEqual(res.body.string, #"{"error":"datacircle: the API answered 500 Internal Server Error"}"#)
            }
            try await app.test(.GET, "/datacircle/providers/getprospect?plans=none&limit=3") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"planCount\": 3"))
            }
            // Vapor sends HEAD to the GET route; its server drops the body (scripts/check.sh reads it served).
            try await app.test(.HEAD, "/datacircle/apis") { res async in
                XCTAssertEqual(res.status, .ok)
            }
            XCTAssertEqual(standIn.requests.map(\.url), [
                "/v1/apis",
                "/v1/apis/email-finder/best?limit=3",
                "/v1/apis/nope/best",
                "/v1/apis/a%20b%2Fc/best",
                "/v1/plans?api=email-finder&query=a%2Bb&sort=price&limit=5&offset=1",
                "/v1/plans?query=busy-long",
                "/v1/plans?query=boom",
                "/v1/providers/getprospect?plans=none",
                "/v1/apis",
            ])
        }
    }

    func testRoutesPastTheTimeoutAndDown() async throws {
        try await withStandIn(timeout: .seconds(1)) { app, _ in
            app.http.client.configuration.timeout.connect = .milliseconds(500)
            try app.register(collection: DatacircleRoutes())
            try await app.test(.GET, "/plans?query=slow") { res async in
                XCTAssertEqual(res.status, .gatewayTimeout)
                XCTAssertEqual(res.body.string, #"{"error":"datacircle: no answer in 1.0 s"}"#)
            }
            app.datacircle.configuration.baseURL = "http://127.0.0.1:9/v1"
            app.datacircle.configuration.timeout = .seconds(20)
            try await app.test(.GET, "/apis") { res async in
                XCTAssertEqual(res.status, .badGateway)
                XCTAssertTrue(res.body.string.hasPrefix(#"{"error":"datacircle: the API could not be reached"#))
            }
        }
    }

    func testAHandlerOnReqDatacircle() async throws {
        try await withStandIn { app, _ in
            app.get("best", ":slug") { req async throws -> [String] in
                let best = try await req.datacircle.bestPlans(req.parameters.get("slug")!, limit: 3)
                return best.plans.map { "\($0.provider) \($0.plan)" }
            }
            app.get("answer", ":slug") { req async throws -> Datacircle.BestPlans in
                try await req.datacircle.bestPlans(req.parameters.get("slug")!)
            }
            try await app.test(.GET, "/best/email-finder") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.body.string, #"["GetProspect Growth 50k"]"#)
            }
            try await app.test(.GET, "/best/nope") { res async in
                XCTAssertEqual(res.status, .notFound)
                let answer = try? JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any]
                XCTAssertEqual(answer?["reason"] as? String, "no API has the slug nope")
                XCTAssertEqual(answer?["error"] as? Bool, true)
            }
            try await app.test(.GET, "/answer/email-finder") { res async throws in
                XCTAssertEqual(res.status, .ok)
                let answer = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any]
                let plan = (answer?["plans"] as? [[String: Any]])?.first
                XCTAssertEqual(plan?["fields"] as? [String], ["email", "status"])
                XCTAssertTrue(plan?["perSecond"] is NSNull)
                XCTAssertEqual(plan?["topUp"] as? Bool, false)
                XCTAssertEqual(plan?["pay"] as? Int, 399)
            }
        }
    }
}

func XCTAssertThrowsDatacircle<T>(
    _ call: @autoclosure () async throws -> T,
    _ status: HTTPResponseStatus,
    _ reason: String?,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ check: (DatacircleError) -> Void = { _ in }
) async {
    do {
        _ = try await call()
        XCTFail("no error", file: file, line: line)
    } catch let error as DatacircleError {
        XCTAssertEqual(error.status, status, error.reason, file: file, line: line)
        if let reason {
            XCTAssertEqual(error.reason, reason, file: file, line: line)
        }
        check(error)
    } catch {
        XCTFail("\(error)", file: file, line: line)
    }
}
