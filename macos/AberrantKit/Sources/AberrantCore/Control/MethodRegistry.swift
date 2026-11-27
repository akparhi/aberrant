public struct MethodRegistry: Sendable {
    public typealias Handler = @Sendable (ControlMethod, JSONRPC.Value?, ControlScope) async throws -> JSONRPC.Value

    private let harnessEnabled: Bool
    private let handlers: [ControlMethod: Handler]

    public init(harnessEnabled: Bool = false, handlers: [ControlMethod: Handler] = [:]) {
        self.harnessEnabled = harnessEnabled
        self.handlers = handlers
    }

    public func handler(for method: ControlMethod) -> Handler? {
        guard let entry = ToolCatalog.entry(for: method), harnessEnabled || entry.capability != .harness else {
            return nil
        }
        return handlers[method] ?? Self.stub(for: method)
    }

    private static func stub(for method: ControlMethod) -> Handler {
        switch method {
        case .statusSet, .statusClear: StatusMethods.handle
        case .notify: NotifyMethods.handle
        case .tabRename: TabsMethods.handle
        case .browserOpen: UrlsMethods.handle
        case .hookEvent: HooksMethods.handle
        case .fileOpen, .diffOpen: FilesMethods.handle
        case .prLink, .prUnlink, .prList: PullRequestsMethods.handle
        case .notesRead, .notesUpdate, .notesAppend: NotesMethods.handle
        case .todosWrite, .todosUpdate, .todosGet: TodosMethods.handle
        case .cuaEnsure, .cuaStatus: CuaMethods.handle
        case .workspaceProjectSelect, .workspaceTabNew, .workspaceTabSelect, .workspaceTabClose, .workspaceTabMove,
             .workspacePanelSet: WorkspaceMethods.handle
        case .workspaceThemeSet, .workspaceThemeCycle: ThemeMethods.handle
        case .debugSnapshot, .debugPerform, .debugCapture, .debugCounters: DebugMethods.handle
        }
    }
}
