import AberrantCore

enum BrowserCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        try CatalogCommand.run("browser", arguments: arguments)
    }
}
