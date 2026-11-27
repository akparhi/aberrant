public struct DebugSnapshot: Sendable {
    let value: JSONRPC.Value

    public init(workspace: WorkspaceState, materializedTabs: Set<TabID>, palette: TerminalPalette? = nil, chrome: ChromeTheme? = nil) {
        var fields: [String: JSONRPC.Value] = [
            "version": .integer(1),
            "selectedProject": workspace.selectedProject.map { .string($0.rawValue) } ?? .null,
            "sidebarCollapsed": .bool(workspace.sidebarCollapsed),
            "theme": .object(["ghostty": .string(workspace.theme.ghostty), "claude": .string(workspace.theme.claude)]),
            "projects": .array(workspace.projects.map { project in
                .object([
                    "id": .string(project.id.rawValue),
                    "name": .string(project.name),
                    "selectedTab": workspace.selectedTab[project.id].map(Self.tabID) ?? .null,
                    "tabs": .array((workspace.tabs[project.id] ?? []).map(Self.tab)),
                    "panel": Self.panel(workspace.panels[project.id] ?? PanelState()),
                ])
            }),
            "materializedTabs": .array(materializedTabs.map { $0.rawValue.uuidString }.sorted().map(JSONRPC.Value.string)),
        ]
        if let palette, let chrome {
            fields["tokens"] = Self.tokens(palette, chrome)
        }
        value = .object(fields)
    }

    private static func tokens(_ palette: TerminalPalette, _ chrome: ChromeTheme) -> JSONRPC.Value {
        func hex(_ color: ThemeColor) -> JSONRPC.Value {
            let value = Int(color.red) << 16 | Int(color.green) << 8 | Int(color.blue)
            return .string("#" + String(("00000" + String(value, radix: 16, uppercase: true)).suffix(6)))
        }
        return .object([
            "terminal": .object([
                "background": hex(palette.background),
                "foreground": hex(palette.foreground),
                "ansi": .array((0..<16).compactMap { palette[ansi: $0] }.map(hex)),
            ]),
            "chrome": .object([
                "background": hex(chrome.background), "surface": hex(chrome.surface), "raised": hex(chrome.raised),
                "selection": hex(chrome.selection), "border": hex(chrome.border), "foreground": hex(chrome.foreground),
                "mutedForeground": hex(chrome.mutedForeground), "accent": hex(chrome.accent),
                "attention": hex(chrome.attention), "success": hex(chrome.success), "danger": hex(chrome.danger),
                "merged": hex(chrome.merged),
            ]),
        ])
    }

    private static func tabID(_ id: TabID) -> JSONRPC.Value {
        .string(id.rawValue.uuidString)
    }

    private static func tab(_ tab: Tab) -> JSONRPC.Value {
        var fields: [String: JSONRPC.Value] = [
            "id": tabID(tab.id),
            "title": .string(tab.displayTitle),
            "titleOverride": tab.titleOverride.map(JSONRPC.Value.string) ?? .null,
            "origin": tab.origin.map(tabID) ?? .null,
            "isPreview": .bool(tab.isPreview),
            "hasUnsavedEdits": .bool(tab.hasUnsavedEdits),
        ]
        switch tab.content {
        case .terminal(let session):
            fields["kind"] = .string("terminal")
            fields["launcher"] = session.launcher.map { .string($0.rawValue) } ?? .null
            fields["terminalTitle"] = session.terminalTitle.map(JSONRPC.Value.string) ?? .null
            fields["passive"] = activity(session.passive)
            fields["agents"] = .array(session.agents.map { agent in
                .object(["agent": .string(agent.agent), "activity": activity(agent.activity)])
            })
            fields["pullRequests"] = .array(session.pullRequests.map { pullRequest($0.ref) })
        case .file(let path):
            fields["kind"] = .string("file")
            fields["path"] = .string(path.rawValue)
        case .diff(let path, let staged):
            fields["kind"] = .string("diff")
            fields["path"] = .string(path.rawValue)
            fields["staged"] = .bool(staged)
        case .pullRequest(let ref):
            fields["kind"] = .string("pullRequest")
            fields["pullRequest"] = pullRequest(ref)
        }
        return .object(fields)
    }

    private static func activity(_ activity: Activity) -> JSONRPC.Value {
        let status: String
        switch activity.status {
        case .idle: status = "idle"
        case .working: status = "working"
        case .needsInput: status = "needsInput"
        }
        return .object(["status": .string(status), "unread": .bool(activity.unread)])
    }

    private static func pullRequest(_ ref: PullRequestRef) -> JSONRPC.Value {
        .object(["host": .string(ref.host), "repo": .string(ref.repo), "number": .integer(Int64(ref.number))])
    }

    private static func panel(_ panel: PanelState) -> JSONRPC.Value {
        .object([
            "open": .bool(panel.isOpen),
            "upper": .string(panel.upper.rawValue),
            "lower": .string(panel.lower.rawValue),
            "collapsed": .array(panel.collapsed.map(\.rawValue).sorted().map(JSONRPC.Value.string)),
            "split": .number(panel.split),
            "width": .number(panel.width),
            "selectedPullRequest": panel.selectedPullRequest.map(pullRequest) ?? .null,
        ])
    }
}
