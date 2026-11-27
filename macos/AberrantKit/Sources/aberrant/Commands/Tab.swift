import AberrantCore

enum TabCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        try CatalogCommand.run("tab", arguments: arguments)
    }
}
