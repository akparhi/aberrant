import ResonantCore

enum NotesCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        try CatalogCommand.run("notes", arguments: arguments)
    }
}
