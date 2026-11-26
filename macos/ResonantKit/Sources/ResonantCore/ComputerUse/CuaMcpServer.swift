public struct CuaMcpServer: Equatable, Sendable {
    public let name: String
    public let command: String
    public let arguments: [String]

    public static func registration(computerUse: Bool) -> Self? {
        guard computerUse else { return nil }
        return Self(name: "resonant-cua", command: "resonant", arguments: ["cua", "mcp"])
    }
}
