# Datacircle for Vapor

Find the best GTM APIs. We benchmark all the GTM APIs and we put the results on our website.

Our website: https://datacircle.dev

This Swift package calls Datacircle's open API, https://api.datacircle.dev/v1, from a [Vapor](https://github.com/vapor/vapor) 4 app. `app.datacircle` and `req.datacircle` make the calls on Vapor's own HTTP client. You can also register four routes in your app. Each route answers a call at your app's address. You need no key and no account.

| Method | Answer | Call | Route |
| --- | --- | --- | --- |
| `listAPIs()` | Every GTM API on Datacircle, with the API's slug, number of plans, number of providers and best plan | `GET /apis` | `/apis` |
| `bestPlans(slug, limit:)` | One API's plans, sorted by score out of 100, best first. Each plan comes with a rank and a price per 1,000 calls | `GET /apis/{slug}/best` | `/apis/:slug/best` |
| `searchPlans(api:query:sort:limit:offset:)` | Plans that match a provider or plan name, on all APIs or on one API. You can sort them by score, provider or price | `GET /plans` | `/plans` |
| `provider(slug, plans:)` | The APIs a provider sells, and the provider's rank on each API | `GET /providers/{slug}` | `/providers/:slug` |

## Install

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/vapor/vapor.git", from: "4.110.0"),
    .package(url: "https://github.com/waynehamadi/vapor-datacircle.git", from: "0.1.0"),
],
targets: [
    .executableTarget(
        name: "App",
        dependencies: [
            .product(name: "Vapor", package: "vapor"),
            .product(name: "VaporDatacircle", package: "vapor-datacircle"),
        ]
    ),
]
```

The package needs Vapor 4.110 or later and Swift 6.0 or later. The package runs on Linux and macOS.

## Call the API in a handler

```swift
import Vapor
import VaporDatacircle

func routes(_ app: Application) throws {
    app.get("best", ":slug") { req async throws -> [String] in
        let best = try await req.datacircle.bestPlans(req.parameters.get("slug")!, limit: 3)
        return best.plans.map { "\($0.provider) \($0.plan)" }
    }
    try app.grouped("datacircle").register(collection: DatacircleRoutes())
}
```

`GET /best/email-finder` gives the 3 best plans for the email-finder API. Each answer from `req.datacircle` is `Content`. Your handler can return the whole answer as the response.

## The routes

`DatacircleRoutes()` registers four routes. Register them under any path. Each route answers `GET` and `HEAD` with the JSON of the API, unchanged:

```sh
curl 'http://127.0.0.1:8080/datacircle/apis/email-finder/best?limit=3'
curl 'http://127.0.0.1:8080/datacircle/plans?api=email-finder&sort=price&limit=5'
curl 'http://127.0.0.1:8080/datacircle/providers/bright-data?plans=best'
```

A route passes on the query parameters of the call and no others. On a refused call, the route answers with the status and error message of the API. A 404 for an unknown API also lists every slug. A 429 keeps the `Retry-After` of the API. On an API error or a lost connection to the API, the route answers 502. With no answer from the API in time, the route answers 504.

## The calls

```swift
import Vapor
import VaporDatacircle

let app = try await Application.make()
let datacircle = app.datacircle

let apis = try await datacircle.listAPIs()
let best = try await datacircle.bestPlans("email-finder", limit: 3)
let cheapest = try await datacircle.searchPlans(api: "email-finder", sort: .price, limit: 5)
let provider = try await datacircle.provider("bright-data", plans: .best)

print("\(apis.count) APIs, \(cheapest.total) plans for \(best.api)")
for plan in best.plans {
    print("\(plan.rank ?? 0). \(plan.provider) \(plan.plan): \(plan.score ?? 0)/100, $\(plan.perThousand ?? 0) per 1,000")
}
print("\(provider.provider) sells \(provider.apis.count) APIs")
try await app.asyncShutdown()
```

Each `Plan` holds these keys: provider, plan, rank, score, price per 1,000, billing and the plan's page on datacircle.dev. `plan.raw` holds every key from the API answer. We explain each key at https://datacircle.dev/fields. `datacircle.raw("/apis/email-finder/best", ["limit": "3"])` gives the raw JSON of any call.

Each call asks for gzip to shrink answers over 10 MB. On a 429 answer, the call waits for the time in the `Retry-After` header. Then the call tries one more time.

## Set up the client

Set the configuration once, in `configure(_:)`:

```swift
app.datacircle.configuration.timeout = .seconds(20)
```

A call times out after 60 seconds by default. Set `configuration.baseURL` to call a different API address. `Datacircle(client:configuration:)` builds a client from any Vapor `Client`.

## Errors

A failed call throws a `DatacircleError`. `status` holds the API's status code on a refusal. An unknown slug gives 404. The status is 502 on an API failure. The status is 504 on an API timeout. `reason` gives the API's error message. The error is an `AbortError`. Throw a `DatacircleError` from your handler. Your server then answers with the error's `status` and `reason`.

## Links

- Our website: https://datacircle.dev
- The API: https://api.datacircle.dev/v1
- The spec of the API: https://api.datacircle.dev/v1/openapi.json
- License: MIT
