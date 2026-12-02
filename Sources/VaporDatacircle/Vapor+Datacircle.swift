import Vapor

extension Application {
    /// Datacircle's API on `app.client`. Set its configuration once, when the app starts:
    /// `app.datacircle.configuration.timeout = .seconds(20)`.
    public var datacircle: Datacircle {
        get {
            Datacircle(client: self.client, configuration: self.storage[DatacircleKey.self] ?? .init())
        }
        set {
            self.storage[DatacircleKey.self] = newValue.configuration
        }
    }

    private struct DatacircleKey: StorageKey {
        typealias Value = Datacircle.Configuration
    }
}

extension Request {
    /// Datacircle's API on `req.client`, with the app's configuration: its calls log to the request's logger.
    public var datacircle: Datacircle {
        Datacircle(client: self.client, configuration: self.application.datacircle.configuration)
    }
}
