public struct CuaMcpServer: Equatable, Sendable {
    public let name: String
    public let command: String
    public let arguments: [String]

    public static func registration(computerUse: Bool) -> Self? {
        guard computerUse else { return nil }
        return Self(name: "aberrant-cua", command: "aberrant", arguments: ["cua", "mcp"])
    }
}
