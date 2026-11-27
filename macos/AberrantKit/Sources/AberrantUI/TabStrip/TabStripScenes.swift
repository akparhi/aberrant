import AberrantCore
import SwiftUI

extension GalleryScene {
    static let tabStripScenes: [GalleryScene] = [
        GalleryScene("tabstrip", size: CGSize(width: 820, height: 230)) { _ in
            TabStripGallery()
        },
        GalleryScene("tabrow-window", size: TabRowMock.size) { TabRowMock(theme: $0, frame: .window) },
        GalleryScene("tabrow-rail", size: TabRowMock.size) { TabRowMock(theme: $0, frame: .rail) },
        GalleryScene("tabrow-diff", size: TabRowMock.size) { TabRowMock(theme: $0, frame: .diff) },
        GalleryScene("tabrow-pr", size: TabRowMock.size) { TabRowMock(theme: $0, frame: .pullRequest) },
        GalleryScene("tabrow-preview", size: TabRowMock.size) { TabRowMock(theme: $0, frame: .preview) },
    ]
}

/// The title row of the mock frames, with their tabs and titles, for side-by-side comparison against
/// `.tmp/shots`: window is z7betm and c4F9HF, rail Ix2xk, diff Y6rRy, pullRequest xsBUs, preview s0vi9.
private struct TabRowMock: View {
    enum Frame { case window, rail, diff, pullRequest, preview }

    static let size = CGSize(width: 1440, height: 80)
    let theme: GalleryTheme
    let frame: Frame

    var body: some View {
        WorkspaceRootView(
            state: state, config: WorkspaceFixtures.config,
            pullRequestStates: [WorkspaceFixtures.pullRequest: .open],
            dispatch: { _ in }, onCommand: { _ in },
            content: { Color.clear }, panel: { Color.clear.frame(width: 320) }
        )
    }

    private var state: WorkspaceState {
        let project = Project(id: ProjectID(rawValue: "context-engineering"), name: "context-engineering",
                              cwd: URL(fileURLWithPath: "/workspace/context-engineering", isDirectory: true),
                              color: .hex("#C08AE0"))
        let path = RepoPath(rawValue: "Sources/AberrantUI/Sidebar/ProjectRow.swift")
        var tabs = [
            tab(1, project, .terminal(TerminalSession(launcher: WorkspaceFixtures.claude.id)), title: "Claude · plan"),
            tab(2, project, .terminal(TerminalSession(launcher: WorkspaceFixtures.codex.id,
                                                      passive: Activity(status: .working))), title: "Codex · review"),
            tab(3, project, .terminal(TerminalSession())),
        ]
        switch frame {
        case .window, .rail: break
        case .diff: tabs.append(tab(4, project, .diff(path, staged: false)))
        case .pullRequest:
            tabs.append(tab(4, project, .pullRequest(WorkspaceFixtures.pullRequest),
                            title: "Right panel: PR viewer with Summary and Code tabs"))
        case .preview: tabs.append(tab(4, project, .file(path), preview: true))
        }
        return WorkspaceState(
            projects: [project], tabs: [project.id: tabs], selectedProject: project.id,
            selectedTab: [project.id: tabs.count == 3 ? tabs[0].id : tabs[3].id],
            panels: [project.id: PanelState(isOpen: frame == .preview)], sidebarCollapsed: frame == .rail,
            theme: theme == .oldestHouse ? WorkspaceFixtures.oldestHouse : WorkspaceFixtures.noctis
        )
    }

    private func tab(_ number: UInt8, _ project: Project, _ content: AberrantCore.TabContent, title: String? = nil,
                     preview: Bool = false) -> AberrantCore.Tab {
        AberrantCore.Tab(
            id: TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0x30, number))),
            project: project.id, content: content, titleOverride: title, isPreview: preview
        )
    }
}

private struct TabStripGallery: View {
    @Environment(\.chromeTheme) private var chrome

    private var tabs: [AberrantCore.Tab] {
        [
            tab(1, .terminal(TerminalSession(launcher: WorkspaceFixtures.claude.id)), title: "Claude · plan"),
            tab(2, .terminal(TerminalSession(launcher: WorkspaceFixtures.codex.id)), title: "Codex · review"),
            tab(3, .terminal(TerminalSession())),
            tab(4, .file(RepoPath(rawValue: "Sources/TabStripView.swift")), preview: true),
            tab(5, .file(RepoPath(rawValue: "README.md")), unsaved: true),
            tab(6, .pullRequest(WorkspaceFixtures.pullRequest), title: "Keep the workspace selection when notes reload"),
        ]
    }

    var body: some View {
        let tabs = tabs
        VStack(alignment: .leading, spacing: 10) {
            Text("Active, inactive, preview and unsaved")
            strip(Array(tabs.prefix(5)), selection: tabs[0].id)
            Text("Hover")
            TabItemView(tab: tabs[1], isSelected: false, isHovered: true, onSelect: {}, onClose: {})
            Text("Overflow")
            strip(tabs, selection: tabs[1].id)
                .frame(width: 360, alignment: .leading)
        }
        .textStyle(.caption)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }

    private func strip(_ tabs: [AberrantCore.Tab], selection: TabID) -> some View {
        TabStripView(tabs: tabs, selectedTab: selection, onSelect: { _ in }, onClose: { _ in }, onNewTab: {})
    }

    private func tab(_ number: UInt8, _ content: AberrantCore.TabContent, title: String? = nil,
                     preview: Bool = false, unsaved: Bool = false) -> AberrantCore.Tab {
        AberrantCore.Tab(
            id: TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))),
            project: WorkspaceFixtures.aberrant.id, content: content, titleOverride: title,
            isPreview: preview, hasUnsavedEdits: unsaved
        )
    }
}
