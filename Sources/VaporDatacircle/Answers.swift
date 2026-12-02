import Vapor

// The API's answers, with the keys that choose a plan. What each key means: https://datacircle.dev/fields

extension Datacircle {
    /// One API on Datacircle, as `GET /apis` gives it.
    public struct API: Content, Hashable {
        /// Its name, as "Employee email".
        public var api: String
        /// Its slug, as "email-finder": the words of its sheet's address on datacircle.dev.
        public var slug: String
        /// How many plans it has.
        public var plans: Int
        /// How many providers sell it.
        public var providers: Int
        /// Its sheet on datacircle.dev, its plans and their prices.
        public var sheetPage: String?
        /// Its best page on datacircle.dev, which ranks its providers. `nil` where it has none.
        public var bestPage: String?
        /// The plan its sheet ranks first, `nil` where none of its plans has a rank.
        public var best: TopPlan?

        public init(from decoder: any Decoder) throws {
            let o = try JSON.object(decoder)
            self.api = o.text("api")
            self.slug = o.text("slug")
            self.plans = o.count("plans")
            self.providers = o.count("providers")
            self.sheetPage = o.link("sheetPage")
            self.bestPage = o.link("bestPage")
            self.best = o["best"]?.objectValue.map(TopPlan.init(object:))
        }
    }

    /// The plan an API's sheet ranks first.
    public struct TopPlan: Content, Hashable {
        /// Who sells it.
        public var provider: String
        /// Its name on the provider's pricing page.
        public var plan: String
        /// Its score out of 100, `nil` until its call is benchmarked.
        public var score: Double?
        /// What 1,000 items cost on it, in dollars, `nil` with no public price.
        public var perThousand: Double?

        public init(from decoder: any Decoder) throws {
            self.init(object: try JSON.object(decoder))
        }

        init(object o: [String: JSON]) {
            self.provider = o.text("provider")
            self.plan = o.text("plan")
            self.score = o.number("score")
            self.perThousand = o.number("perThousand")
        }
    }

    /// One plan of one API, with the keys that choose a plan. `raw` holds the plan as the API gave it, every key
    /// (about 90: its terms, its limits, its fields...), and the plan encodes as `raw`.
    public struct Plan: Content, Hashable {
        /// Who sells it.
        public var provider: String
        /// Its API's name.
        public var api: String
        /// Its name on the provider's pricing page.
        public var plan: String
        /// Its place among its API's scored plans, 1 the best, `nil` on a plan with no score.
        public var rank: Int?
        /// Its score out of 100 on Datacircle's benchmark, `nil` until its call is benchmarked.
        public var score: Double?
        /// What 1,000 items cost on it, in dollars, `nil` with no public price.
        public var perThousand: Double?
        /// What 1,000 items it has no answer for cost, in dollars.
        public var notFoundPerThousand: Double?
        /// How you pay: "free", "monthly", "one-time", "contact"...
        public var billing: String
        /// The plan's price, in `currency`.
        public var pay: Double?
        /// The currency of `pay`, as "USD".
        public var currency: String
        /// The provider's website.
        public var website: String
        /// The page where you buy the plan.
        public var pricingPage: String
        /// The plan's own page on datacircle.dev.
        public var page: String
        /// The plan as the API gave it, every key.
        public var raw: [String: JSON]

        public init(from decoder: any Decoder) throws {
            self.init(object: try JSON.object(decoder))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(self.raw)
        }

        init(object o: [String: JSON]) {
            self.provider = o.text("provider")
            self.api = o.text("api")
            self.plan = o.text("plan")
            self.rank = o.whole("rank")
            self.score = o.number("score")
            self.perThousand = o.number("perThousand")
            self.notFoundPerThousand = o.number("notFoundPerThousand")
            self.billing = o.text("billing")
            self.pay = o.number("pay")
            self.currency = o.text("currency")
            self.website = o.text("website")
            self.pricingPage = o.text("pricingPage")
            self.page = o.text("page")
            self.raw = o
        }
    }

    /// Who is best for one API, as `GET /apis/{slug}/best` gives it.
    public struct BestPlans: Content, Hashable {
        /// The API's name.
        public var api: String
        /// The API's slug.
        public var slug: String
        /// Its sheet on datacircle.dev.
        public var sheetPage: String?
        /// Its best page on datacircle.dev, `nil` where it has none.
        public var bestPage: String?
        /// How many plans the API has.
        public var total: Int
        /// Its plans, best first, up to the limit.
        public var plans: [Plan]

        public init(from decoder: any Decoder) throws {
            let o = try JSON.object(decoder)
            self.api = o.text("api")
            self.slug = o.text("slug")
            self.sheetPage = o.link("sheetPage")
            self.bestPage = o.link("bestPage")
            self.total = o.count("total")
            self.plans = o.plans("plans")
        }
    }

    /// The plans a search found, as `GET /plans` gives them.
    public struct PlanSearch: Content, Hashable {
        /// How many plans were found.
        public var total: Int
        /// How many found plans were skipped first.
        public var offset: Int
        /// The API's sheet on datacircle.dev, on a search of one API.
        public var sheetPage: String?
        /// The API's best page on datacircle.dev, on a search of one API that has one.
        public var bestPage: String?
        /// Up to the limit of the plans found, each with its rank on its API.
        public var plans: [Plan]

        public init(from decoder: any Decoder) throws {
            let o = try JSON.object(decoder)
            self.total = o.count("total")
            self.offset = o.count("offset")
            self.sheetPage = o.link("sheetPage")
            self.bestPage = o.link("bestPage")
            self.plans = o.plans("plans")
        }
    }

    /// One provider on every API it sells, as `GET /providers/{slug}` gives it.
    public struct Provider: Content, Hashable {
        /// Its name.
        public var provider: String
        /// Its slug, as "bright-data".
        public var slug: String
        /// Its website.
        public var website: String
        /// The APIs it sells, each with its rank there.
        public var apis: [ProviderAPI]

        public init(from decoder: any Decoder) throws {
            let o = try JSON.object(decoder)
            self.provider = o.text("provider")
            self.slug = o.text("slug")
            self.website = o.text("website")
            self.apis = (o["apis"]?.arrayValue ?? []).compactMap { $0.objectValue.map(ProviderAPI.init(object:)) }
        }
    }

    /// One API a provider sells.
    public struct ProviderAPI: Content, Hashable {
        /// The API's name.
        public var api: String
        /// The API's slug.
        public var slug: String
        /// The provider's place among the API's providers, each by its best plan, 1 the best; `nil` with no score.
        public var rank: Int?
        /// The API's sheet on datacircle.dev.
        public var sheetPage: String?
        /// The API's best page on datacircle.dev, `nil` where it has none.
        public var bestPage: String?
        /// How many plans the provider has on the API, whichever plans were asked.
        public var planCount: Int
        /// The provider's plans on the API, best first: every one, its best alone, or none, as asked.
        public var plans: [Plan]

        public init(from decoder: any Decoder) throws {
            self.init(object: try JSON.object(decoder))
        }

        init(object o: [String: JSON]) {
            self.api = o.text("api")
            self.slug = o.text("slug")
            self.rank = o.whole("rank")
            self.sheetPage = o.link("sheetPage")
            self.bestPage = o.link("bestPage")
            self.planCount = o.count("planCount")
            self.plans = o.plans("plans")
        }
    }

    /// The order of a plan search.
    public enum Sort: String, Codable, Sendable, CaseIterable {
        /// Best first, as on the sheet: each API's plans together, plans with no score last.
        case score
        /// By the provider's name.
        case provider
        /// Cheapest first, by the price of 1,000 items.
        case price
    }

    /// Which of a provider's plans each of its APIs gives.
    public enum ProviderPlans: String, Codable, Sendable, CaseIterable {
        /// Every one.
        case all
        /// Its best plan there alone.
        case best
        /// No plans: each API's rank and plan count alone.
        case none
    }

    /// A JSON value as the API gave it.
    public enum JSON: Codable, Sendable, Hashable {
        case null
        case bool(Bool)
        case number(Double)
        case string(String)
        case array([JSON])
        case object([String: JSON])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([JSON].self) {
                self = .array(value)
            } else {
                self = .object(try container.decode([String: JSON].self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .null: try container.encodeNil()
            case .bool(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .array(let value): try container.encode(value)
            case .object(let value): try container.encode(value)
            }
        }

        public var stringValue: String? {
            if case .string(let value) = self { return value }
            return nil
        }

        public var doubleValue: Double? {
            if case .number(let value) = self { return value }
            return nil
        }

        public var boolValue: Bool? {
            if case .bool(let value) = self { return value }
            return nil
        }

        public var arrayValue: [JSON]? {
            if case .array(let value) = self { return value }
            return nil
        }

        public var objectValue: [String: JSON]? {
            if case .object(let value) = self { return value }
            return nil
        }

        public var isNull: Bool {
            self == .null
        }

        static func object(_ decoder: any Decoder) throws -> [String: JSON] {
            try decoder.singleValueContainer().decode([String: JSON].self)
        }
    }
}

extension [String: Datacircle.JSON] {
    /// Text, from a string or a number; empty from null or anything else.
    func text(_ key: String) -> String {
        switch self[key] {
        case .string(let value): value
        case .number(let value): value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        default: ""
        }
    }

    /// A number, `nil` from null or anything else.
    func number(_ key: String) -> Double? {
        self[key]?.doubleValue
    }

    /// A whole number, `nil` from null or anything else.
    func whole(_ key: String) -> Int? {
        self.number(key).flatMap { $0 == $0.rounded() && abs($0) < 1e15 ? Int($0) : nil }
    }

    /// A count, 0 from null or anything else.
    func count(_ key: String) -> Int {
        self.whole(key) ?? 0
    }

    /// A link, `nil` from null or anything else.
    func link(_ key: String) -> String? {
        self[key]?.stringValue
    }

    func plans(_ key: String) -> [Datacircle.Plan] {
        (self[key]?.arrayValue ?? []).compactMap { $0.objectValue.map(Datacircle.Plan.init(object:)) }
    }
}
