public enum ControlProtocol {
    public static let version = 1
    public static let maximumRequestBytes = 1_048_576
    public static let partialLineTimeout: Duration = .seconds(5)
    public static let requestTimeout: Duration = .seconds(10)
    public static let operationLedgerCapacity = 256
    public static let operationRetention: Duration = .seconds(600)
    public static let helloMethod = "hello"

    public struct HelloRequest: Codable, Equatable, Sendable {
        public let `protocol`: Int
        public let client: String
        public let token: String?

        public init(protocol: Int = ControlProtocol.version, client: String, token: String? = nil) {
            self.protocol = `protocol`
            self.client = client
            self.token = token
        }
    }

    public struct HelloResponse: Codable, Equatable, Sendable {
        public let `protocol`: Int
        public let instance: String
        public let capabilities: [Capability]

        public init(protocol: Int = ControlProtocol.version, instance: String, capabilities: [Capability]) {
            self.protocol = `protocol`
            self.instance = instance
            self.capabilities = capabilities
        }
    }
}

public struct OperationKey: Codable, Equatable, Sendable {
    public struct Identity: Hashable, Sendable {
        public let client: String
        public let key: String
    }

    public let client: String
    public let key: String
    public let retry: Bool?

    public init(client: String, key: String, retry: Bool = false) {
        self.client = client
        self.key = key
        self.retry = retry ? true : nil
    }

    public var identity: Identity { Identity(client: client, key: key) }
    public var isRetry: Bool { retry == true }
}
