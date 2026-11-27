import AberrantCore

enum StatusCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        try CatalogCommand.run("status", arguments: arguments)
    }
}

enum CatalogCommand {
    static func run(_ group: String, arguments: [String]) throws -> JSONRPC.Value {
        let argv = [group] + arguments
        for entry in ToolCatalog.entries {
            guard let route = entry.cli.first(where: { argv.starts(with: $0.path) }) else { continue }
            let params = try parse(argv.dropFirst(route.path.count), route: route, schema: entry.inputSchema)
            guard let client = try SocketClient.connect() else { return .null }
            return try client.call(entry.method, params: params)
        }
        throw JSONRPC.RPCError(code: .methodNotFound)
    }

    private static func parse(
        _ arguments: ArraySlice<String>, route: ToolCatalog.CLIRoute, schema: JSONRPC.Value
    ) throws -> JSONRPC.Value {
        let invalid = JSONRPC.RPCError(code: .invalidParams)
        guard case .object(let shape) = schema,
              case .object(let properties) = shape["properties"],
              case .array(let required) = shape["required"] else { throw invalid }

        let requiredNames = required.compactMap { value -> String? in
            guard case .string(let name) = value else { return nil }
            return name
        }
        let positionals = route.operands.isEmpty ? requiredNames : route.operands
        var args = arguments
        var fields: [String: JSONRPC.Value] = [:]
        for name in positionals {
            guard let value = args.popFirst(), !value.hasPrefix("--") else { throw invalid }
            fields[name] = try string(value, for: properties[name])
        }
        while let option = args.popFirst() {
            let name = String(option.dropFirst(2))
            guard option.hasPrefix("--"), fields[name] == nil,
                  let value = args.popFirst(), !value.hasPrefix("--") else { throw invalid }
            fields[name] = try string(value, for: properties[name])
        }
        return .object(fields)
    }

    private static func string(_ value: String, for property: JSONRPC.Value?) throws -> JSONRPC.Value {
        let invalid = JSONRPC.RPCError(code: .invalidParams)
        guard case .object(let property) = property else { throw invalid }
        let string = JSONRPC.Value.string(value)
        if case .array(let choices) = property["enum"], !choices.contains(string) { throw invalid }
        guard property["type"] == .string("string") || property["type"] == .array([.string("string"), .string("null")])
        else { throw invalid }
        return string
    }
}
