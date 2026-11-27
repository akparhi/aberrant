import AberrantCore

enum WorkspaceCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        try CatalogCommand.run("workspace", arguments: arguments)
    }
}
