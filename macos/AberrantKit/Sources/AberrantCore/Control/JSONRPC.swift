public enum JSONRPC {
    public enum Version: String, Codable, Sendable {
        case v2 = "2.0"
    }

    public indirect enum Value: Codable, Equatable, Sendable {
        case null
        case bool(Bool)
        case integer(Int64)
        case number(Double)
        case string(String)
        case array([Value])
        case object([String: Value])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int64.self) {
                self = .integer(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([Value].self) {
                self = .array(value)
            } else {
                self = .object(try container.decode([String: Value].self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .null: try container.encodeNil()
            case .bool(let value): try container.encode(value)
            case .integer(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .array(let value): try container.encode(value)
            case .object(let value): try container.encode(value)
            }
        }
    }

    public enum ID: Codable, Equatable, Sendable {
        case null
        case integer(Int64)
        case number(Double)
        case string(String)

        public init(from decoder: any Decoder) throws {
            switch try Value(from: decoder) {
            case .null: self = .null
            case .integer(let value): self = .integer(value)
            case .number(let value): self = .number(value)
            case .string(let value): self = .string(value)
            default:
                throw DecodingError.typeMismatch(
                    ID.self,
                    .init(codingPath: decoder.codingPath, debugDescription: "Expected a string, number, or null ID")
                )
            }
        }

        public func encode(to encoder: any Encoder) throws {
            let value: Value = switch self {
            case .null: .null
            case .integer(let value): .integer(value)
            case .number(let value): .number(value)
            case .string(let value): .string(value)
            }
            try value.encode(to: encoder)
        }
    }

    public struct Request: Codable, Equatable, Sendable {
        public let jsonrpc: Version
        public let id: ID
        public let method: String
        public let params: Value?
        public let op: OperationKey?

        public init(id: ID, method: String, params: Value? = nil, op: OperationKey? = nil) {
            self.jsonrpc = .v2
            self.id = id
            self.method = method
            self.params = params
            self.op = op
        }
    }

    public struct Response: Codable, Equatable, Sendable {
        public enum Outcome: Equatable, Sendable {
            case result(Value)
            case error(RPCError)
        }

        public let jsonrpc: Version
        public let id: ID
        public let outcome: Outcome

        public init(id: ID, outcome: Outcome) {
            self.jsonrpc = .v2
            self.id = id
            self.outcome = outcome
        }

        private enum CodingKeys: String, CodingKey {
            case jsonrpc, id, result, error
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            jsonrpc = try container.decode(Version.self, forKey: .jsonrpc)
            id = try container.decode(ID.self, forKey: .id)
            switch (container.contains(.result), container.contains(.error)) {
            case (true, false): outcome = .result(try container.decode(Value.self, forKey: .result))
            case (false, true): outcome = .error(try container.decode(RPCError.self, forKey: .error))
            default:
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Expected exactly one of result and error"
                ))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(jsonrpc, forKey: .jsonrpc)
            try container.encode(id, forKey: .id)
            switch outcome {
            case .result(let value): try container.encode(value, forKey: .result)
            case .error(let error): try container.encode(error, forKey: .error)
            }
        }
    }

    public struct RPCError: Error, Codable, Equatable, Sendable {
        public let code: Int
        public let message: String
        public let data: Value?

        public init(code: ErrorCode, data: Value? = nil) {
            self.code = code.rawValue
            self.message = code.wireName
            self.data = data
        }
    }

    public enum ErrorCode: Int, Codable, Sendable {
        case parseError = -32700
        case invalidRequest = -32600
        case methodNotFound = -32601
        case invalidParams = -32602
        case internalError = -32603
        case unauthenticated = -32001
        case forbidden = -32002
        case notFound = -32003
        case conflict = -32004
        case keyReused = -32005
        case tooLarge = -32006
        case deadlineExceeded = -32007
        case unavailable = -32008
        case unsupportedProtocol = -32010
        case operationExpired = -32011

        public var wireName: String {
            switch self {
            case .parseError: "parse_error"
            case .invalidRequest: "invalid_request"
            case .methodNotFound: "method_not_found"
            case .invalidParams: "invalid_params"
            case .internalError: "internal_error"
            case .unauthenticated: "unauthenticated"
            case .forbidden: "forbidden"
            case .notFound: "not_found"
            case .conflict: "conflict"
            case .keyReused: "key_reused"
            case .tooLarge: "too_large"
            case .deadlineExceeded: "deadline_exceeded"
            case .unavailable: "unavailable"
            case .unsupportedProtocol: "unsupported_protocol"
            case .operationExpired: "operation_expired"
            }
        }
    }
}
