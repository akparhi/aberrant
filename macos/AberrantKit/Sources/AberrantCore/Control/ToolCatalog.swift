public enum ToolCatalog {
    public struct CLIRoute: Equatable, Sendable {
        public let path: [String]
        public let operands: [String]

        fileprivate init(_ path: [String], operands: [String] = []) {
            self.path = path
            self.operands = operands
        }
    }

    public struct MCPTool: Equatable, Sendable {
        public let name: String
        public let description: String
        public let destructive: Bool

        fileprivate init(_ name: String, _ description: String, destructive: Bool = false) {
            self.name = name
            self.description = description
            self.destructive = destructive
        }
    }

    public enum OperationPolicy: Equatable, Sendable {
        case readOnly

        /// A fresh mutation requires a new `op` key. A retry sets `op.retry: true`, keeps the original key,
        /// and targets the same server instance. Reserve the key in the token scope before dispatch.
        /// A matching key shares the original result, even while it is pending. Compare the method and params,
        /// excluding the RPC ID and retry marker. Reject a changed payload with `key_reused`.
        /// If a retry finds no entry, return `operation_expired` without dispatch. This covers eviction,
        /// expiration, and a first request that never arrived. Do not resubmit it as a fresh mutation.
        case keyed
    }

    public struct Entry: Equatable, Sendable {
        public let method: ControlMethod
        public let capability: Capability
        public let operation: OperationPolicy
        public let inputSchema: JSONRPC.Value
        public let cli: [CLIRoute]
        public let mcp: MCPTool?
    }

    public static let entries: [Entry] = [
        tab(.statusSet, .keyed, schema([
            "status": strings("idle", "working", "needs_input"), "detail": string,
        ], required: ["status"]), cli: [.init(["status", "set"])], mcp: .init("set_status", "Set this tab's status.")),
        tab(.statusClear, .keyed, empty),
        tab(.notify, .keyed, schema(["title": string, "body": string], required: ["title", "body"]),
            cli: [.init(["notify"])], mcp: .init("notify", "Send a notification from this tab.")),
        tab(.tabRename, .keyed, schema(["title": nullableString], required: ["title"]),
            cli: [.init(["tab", "rename"])], mcp: .init("rename_tab", "Rename this tab.")),
        tab(.browserOpen, .keyed, urlInput, cli: [.init(["browser", "open"])]),
        tab(.hookEvent, .keyed, schema([
            "agent": strings("claude", "codex"), "agent_key": string, "generation": integer,
            "event": string, "session_id": string, "transcript_path": string, "source": string,
            "version": string, "task_list": string,
        ], required: ["agent", "agent_key", "event"]), cli: [.init(["hook", "claude"]), .init(["hook", "codex"])]),
        tab(.fileOpen, .keyed, schema(["path": string, "pin": boolean], required: ["path"]),
            cli: [.init(["open"], operands: ["path"])], mcp: .init("open_file", "Open a file in this project.")),
        tab(.diffOpen, .keyed, schema(["path": string, "staged": boolean, "pin": boolean], required: ["path"]),
            cli: [.init(["diff"], operands: ["path"])], mcp: .init("open_diff", "Open a file's diff in this project.")),
        tab(.prLink, .keyed, urlInput, cli: [.init(["pr", "link"], operands: ["url"])],
            mcp: .init("link_pull_request", "Link a pull request to this tab.")),
        tab(.prUnlink, .keyed, urlInput, cli: [.init(["pr", "unlink"], operands: ["url"])],
            mcp: .init("unlink_pull_request", "Unlink a pull request from this tab.", destructive: true)),
        tab(.prList, .readOnly, empty, cli: [.init(["pr", "list"])],
            mcp: .init("list_tab_pull_requests", "List this tab's pull requests.")),
        tab(.notesRead, .readOnly, empty, cli: [.init(["notes", "get"])],
            mcp: .init("notes_read", "Read this project's notes and revision.")),
        tab(.notesUpdate, .keyed, schema(["content": string, "base_revision": string], required: ["content", "base_revision"]),
            cli: [.init(["notes", "set"])], mcp: .init("notes_update", "Replace notes at a known revision.")),
        tab(.notesAppend, .keyed, schema(["text": string], required: ["text"]),
            cli: [.init(["notes", "append"])], mcp: .init("notes_append", "Append text to this project's notes.")),
        tab(.todosWrite, .keyed, schema(["items": .object([
            "type": .string("array"), "maxItems": .integer(200), "items": todoItem,
        ])], required: ["items"]), cli: [.init(["todos", "set"])],
            mcp: .init("todos_write", "Replace this tab's published todo list.")),
        tab(.todosUpdate, .keyed, schema(["id": string, "status": todoStatus, "text": todoText], required: ["id"]),
            cli: [.init(["todos", "update"])], mcp: .init("todos_update", "Update an item in this tab's published todo list.")),
        tab(.todosGet, .readOnly, empty, cli: [.init(["todos", "get"])]),
        tab(.cuaEnsure, .keyed, empty, cli: [.init(["cua", "mcp"])]),
        tab(.cuaStatus, .readOnly, empty, cli: [.init(["cua", "status"])]),
        harness(.workspaceProjectSelect, .keyed, schema(["project_id": string], required: ["project_id"])),
        harness(.workspaceTabNew, .keyed, schema(["project_id": string, "launcher": string], required: ["project_id"])),
        harness(.workspaceTabSelect, .keyed, tabInput),
        harness(.workspaceTabClose, .keyed, schema(["tab_id": string, "discard_edits": boolean], required: ["tab_id"])),
        harness(.workspaceTabMove, .keyed, schema(["tab_id": string, "index": integer], required: ["tab_id", "index"])),
        harness(.workspaceThemeSet, .keyed, schema(["ghostty": string, "claude": string], required: ["ghostty", "claude"])),
        harness(.workspaceThemeCycle, .keyed, empty),
        harness(.workspacePanelSet, .keyed, schema([
            "project_id": string, "open": boolean, "upper": strings("files", "changes", "pullRequests"),
            "lower": strings("todos", "notes"), "split": number, "width": number,
        ], required: ["project_id"])),
        harness(.debugSnapshot, .readOnly, empty),
        harness(.debugPerform, .keyed, schema(["action": string, "target": string], required: ["action", "target"])),
        harness(.debugCapture, .readOnly, empty),
        harness(.debugCounters, .readOnly, empty),
    ]

    private static let byMethod = Dictionary(uniqueKeysWithValues: entries.map { ($0.method, $0) })

    public static func entry(for method: ControlMethod) -> Entry? {
        byMethod[method]
    }

    private static func tab(
        _ method: ControlMethod, _ operation: OperationPolicy, _ schema: JSONRPC.Value,
        cli: [CLIRoute] = [], mcp: MCPTool? = nil
    ) -> Entry {
        Entry(method: method, capability: .tab, operation: operation, inputSchema: schema, cli: cli, mcp: mcp)
    }

    private static func harness(_ method: ControlMethod, _ operation: OperationPolicy, _ schema: JSONRPC.Value) -> Entry {
        Entry(method: method, capability: .harness, operation: operation, inputSchema: schema, cli: [], mcp: nil)
    }

    private static let string: JSONRPC.Value = .object(["type": .string("string")])
    private static let nullableString: JSONRPC.Value = .object(["type": .array([.string("string"), .string("null")])])
    private static let boolean: JSONRPC.Value = .object(["type": .string("boolean")])
    private static let integer: JSONRPC.Value = .object(["type": .string("integer")])
    private static let number: JSONRPC.Value = .object(["type": .string("number")])
    private static let empty = schema([:])
    private static let urlInput = schema(["url": string], required: ["url"])
    private static let tabInput = schema(["tab_id": string], required: ["tab_id"])
    private static let todoStatus = strings("pending", "in_progress", "completed")
    private static let todoText: JSONRPC.Value = .object(["type": .string("string"), "maxLength": .integer(500)])
    private static let todoItem = schema([
        "id": string, "text": todoText, "active_text": todoText, "status": todoStatus, "parent_id": string,
    ], required: ["text", "status"])

    private static func strings(_ values: String...) -> JSONRPC.Value {
        .object(["type": .string("string"), "enum": .array(values.map(JSONRPC.Value.string))])
    }

    private static func schema(_ properties: [String: JSONRPC.Value], required: [String] = []) -> JSONRPC.Value {
        .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(required.map(JSONRPC.Value.string)),
            "additionalProperties": .bool(false),
        ])
    }
}
