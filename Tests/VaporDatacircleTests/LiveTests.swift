import Foundation
import Vapor
import VaporDatacircle
import XCTVapor

/// Each call on the live API: DATACIRCLE_LIVE=1 swift test.
final class LiveTests: XCTestCase {
    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DATACIRCLE_LIVE"] == "1", "DATACIRCLE_LIVE=1 calls the live API")
    }

    func testEachCallLive() async throws {
        let app = try await Application.make(.testing)
        do {
            try await self.eachCall(app)
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func eachCall(_ app: Application) async throws {
        let apis = try await app.datacircle.listAPIs()
        XCTAssertGreaterThan(apis.count, 100)
        let finder = try XCTUnwrap(apis.first { $0.slug == "email-finder" })
        XCTAssertGreaterThan(finder.plans, 1000)
        XCTAssertNotNil(finder.best?.score)

        let best = try await app.datacircle.bestPlans("email-finder", limit: 3)
        XCTAssertEqual(best.plans.map(\.rank), [1, 2, 3])
        XCTAssertEqual(best.bestPage, "https://datacircle.dev/best-email-finder-api")
        XCTAssertTrue(best.plans.allSatisfy { $0.score != nil && $0.page.hasPrefix("https://datacircle.dev/") && $0.raw.count > 40 })

        let cheapest = try await app.datacircle.searchPlans(api: "email-finder", sort: .price, limit: 5)
        XCTAssertEqual(cheapest.plans.count, 5)
        XCTAssertEqual(cheapest.sheetPage, "https://datacircle.dev/email-finder-api-pricing")
        let prices = cheapest.plans.compactMap(\.perThousand)
        XCTAssertEqual(prices, prices.sorted())

        let found = try await app.datacircle.searchPlans(query: "bright data", limit: 2, offset: 1)
        XCTAssertEqual(found.offset, 1)
        XCTAssertTrue(found.plans.allSatisfy { $0.provider == "Bright Data" })

        let provider = try await app.datacircle.provider("bright-data", plans: .best)
        XCTAssertEqual(provider.provider, "Bright Data")
        XCTAssertGreaterThan(provider.apis.count, 5)
        XCTAssertTrue(provider.apis.allSatisfy { $0.plans.count == 1 && $0.planCount >= 1 })
        let all = try await app.datacircle.provider("bright-data")
        XCTAssertGreaterThan(all.apis.map(\.plans.count).reduce(0, +), provider.apis.count)

        let raw = try await app.datacircle.raw("/apis/email-finder/best", ["limit": "1"])
        XCTAssertTrue(raw.getString(at: raw.readerIndex, length: raw.readableBytes)?.contains("\"rank\": 1") ?? false)

        await XCTAssertThrowsDatacircle(try await app.datacircle.bestPlans("nope"), .notFound, "no API has the slug nope") {
            XCTAssertTrue($0.body.map { String(buffer: $0) }?.contains("\"email-finder\"") ?? false)
        }
        await XCTAssertThrowsDatacircle(try await app.datacircle.searchPlans(limit: 99), .badRequest, nil)
        await XCTAssertThrowsDatacircle(try await app.datacircle.provider("nope"), .notFound, nil)

        // The live API packs what it is asked to pack.
        let packed = try await app.client.get(URI(string: Datacircle.baseURL + "/apis"), headers: ["Accept-Encoding": "gzip"])
        XCTAssertEqual(packed.headers.first(name: "Content-Encoding"), "gzip")
    }

    func testRoutesGiveTheAPIsOwnAnswer() async throws {
        let app = try await Application.make(.testing)
        do {
            try await self.routes(app)
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func routes(_ app: Application) async throws {
        try app.grouped("datacircle").register(collection: DatacircleRoutes())
        for (path, status) in [
            ("/apis", HTTPStatus.ok),
            ("/apis/email-finder/best?limit=3", .ok),
            ("/plans?api=email-finder&sort=price&limit=5", .ok),
            ("/plans?query=bright%20data&limit=2", .ok),
            ("/providers/bright-data?plans=best", .ok),
            ("/apis/nope/best", .notFound),
            ("/plans?limit=99", .badRequest),
        ] {
            let own = try await app.client.get(URI(string: Datacircle.baseURL + path))
            try await app.test(.GET, "/datacircle" + path) { res async throws in
                XCTAssertEqual(res.status, status, path)
                XCTAssertEqual(own.status, status, path)
                let mine = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? NSObject
                let theirs = try JSONSerialization.jsonObject(with: Data(own.body!.readableBytesView)) as? NSObject
                XCTAssertEqual(mine, theirs, path)
            }
        }
    }
}
