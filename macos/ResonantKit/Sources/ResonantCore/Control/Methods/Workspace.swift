import Foundation

public enum WorkspaceMethods {
    public static func handlers(
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        let dispatch: MethodRegistry.Handler = { method, params, scope in
            guard scope == .harness else { throw JSONRPC.RPCError(code: .forbidden) }
            guard case .object(let fields) = params else { throw invalidParams }
            switch method {
            case .workspaceProjectSelect:
                guard fields.count == 1 else { throw invalidParams }
                try await send(.selectProject(projectID(fields)))
            case .workspaceTabNew:
                let project = try projectID(fields)
                guard fields.keys.allSatisfy({ $0 == "project_id" || $0 == "launcher" }) else { throw invalidParams }
                let launcher: LauncherID?
                switch fields["launcher"] {
                case .none: launcher = nil
                case .string(let value): launcher = LauncherID(rawValue: value)
                default: throw invalidParams
                }
                let tab = TabID(rawValue: UUID())
                try await send(.newTab(project, .terminal(.init(launcher: launcher)), id: tab))
                return .object(["tab_id": .string(tab.rawValue.uuidString)])
            case .workspaceTabSelect:
                guard fields.count == 1 else { throw invalidParams }
                try await send(.selectTab(tabID(fields)))
            case .workspaceTabClose:
                let tab = try tabID(fields)
                guard fields.keys.allSatisfy({ $0 == "tab_id" || $0 == "discard_edits" }) else { throw invalidParams }
                let discard: Bool
                switch fields["discard_edits"] {
                case .none: discard = false
                case .bool(let value): discard = value
                default: throw invalidParams
                }
                try await send(.closeTab(tab, discardEdits: discard))
            case .workspaceTabMove:
                guard fields.count == 2, case .integer(let rawIndex) = fields["index"],
                      let index = Int(exactly: rawIndex) else { throw invalidParams }
                try await send(.moveTab(tabID(fields), toIndex: index))
            case .workspacePanelSet:
                for command in try panelCommands(fields) {
                    try await send(command)
                }
            default:
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            return .null
        }
        return [
            .workspaceProjectSelect: dispatch, .workspaceTabNew: dispatch, .workspaceTabSelect: dispatch,
            .workspaceTabClose: dispatch, .workspaceTabMove: dispatch, .workspacePanelSet: dispatch,
        ]
    }

    private static let invalidParams = JSONRPC.RPCError(code: .invalidParams)

    private static func projectID(_ fields: [String: JSONRPC.Value]) throws -> ProjectID {
        guard case .string(let id) = fields["project_id"] else { throw invalidParams }
        return ProjectID(rawValue: id)
    }

    private static func tabID(_ fields: [String: JSONRPC.Value]) throws -> TabID {
        guard case .string(let rawID) = fields["tab_id"], let id = UUID(uuidString: rawID) else { throw invalidParams }
        return TabID(rawValue: id)
    }

    private static func panelCommands(_ fields: [String: JSONRPC.Value]) throws -> [WorkspaceCommand] {
        let project = try projectID(fields)
        guard fields.keys.allSatisfy({ ["project_id", "open", "upper", "lower", "split", "width"].contains($0) }) else {
            throw invalidParams
        }
        var commands: [WorkspaceCommand] = []
        if let value = fields["open"] {
            guard case .bool(let open) = value else { throw invalidParams }
            commands.append(.setPanelOpen(project, open))
        }
        if let value = fields["upper"] {
            guard case .string(let name) = value, let mode = UpperMode(rawValue: name) else { throw invalidParams }
            commands.append(.setUpperMode(project, mode))
        }
        if let value = fields["lower"] {
            guard case .string(let name) = value, let mode = LowerMode(rawValue: name) else { throw invalidParams }
            commands.append(.setLowerMode(project, mode))
        }
        if let value = fields["split"] {
            commands.append(.setPanelSplit(project, try number(value)))
        }
        if let value = fields["width"] {
            commands.append(.setPanelWidth(project, try number(value)))
        }
        return commands
    }

    private static func number(_ value: JSONRPC.Value) throws -> Double {
        switch value {
        case .integer(let integer): Double(integer)
        case .number(let number) where number.isFinite: number
        default: throw invalidParams
        }
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
