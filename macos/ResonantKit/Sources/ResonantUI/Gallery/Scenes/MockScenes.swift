import Foundation
import ResonantCore
import SwiftUI

/// Scenes whose fixture text matches a mock frame in `design/resonant.pen`, for `resonant/scripts/parity.ts`.
extension GalleryScene {
    public static let mockScenes: [GalleryScene] = [
        GalleryScene("mock-main", size: CGSize(width: 1440, height: 900)) { theme in
            MockMainWindow(theme: theme)
        }
    ]
}

/// Frames z7betm (Oldest House) and c4F9HF (Noctis): five projects, three tabs, no panel.
private struct MockMainWindow: View {
    let theme: GalleryTheme

    var body: some View {
        WorkspaceRootView(
            state: state, config: WorkspaceFixtures.config, dispatch: { _ in }, onCommand: { _ in },
            content: { Color.clear }, panel: { EmptyView() }
        )
    }

    private var state: WorkspaceState {
        let projects = [
            project("context-engineering", color: "#C08AE0"),
            project("athena-web", color: "#5B7FC9"),
            project("workspace", color: "#FF4D4F"),
            project("live-trade", color: "#A8C266"),
            project("Samsung", color: "#5B7FC9"),
        ]
        let selected = projects[0].id
        let working = AgentInstance(
            key: AgentKey(rawValue: "1:1"), agent: "codex", generation: 1, sessionID: "mock",
            activity: Activity(status: .working)
        )
        let tabs = [
            Tab(id: tabID(1), project: selected, content: .terminal(TerminalSession(launcher: WorkspaceFixtures.claude.id)),
                titleOverride: "Claude · plan"),
            Tab(id: tabID(2), project: selected,
                content: .terminal(TerminalSession(launcher: WorkspaceFixtures.codex.id, agents: [working])),
                titleOverride: "Codex · review"),
            Tab(id: tabID(3), project: selected, content: .terminal(TerminalSession())),
        ]
        return WorkspaceState(
            projects: projects,
            tabs: [selected: tabs],
            selectedProject: selected,
            selectedTab: [selected: tabs[0].id],
            panels: [selected: PanelState(isOpen: false)],
            theme: theme == .oldestHouse ? WorkspaceFixtures.oldestHouse : WorkspaceFixtures.noctis
        )
    }

    private func project(_ name: String, color: String) -> Project {
        Project(id: ProjectID(rawValue: name), name: name,
                cwd: URL(fileURLWithPath: "/workspace/\(name)", isDirectory: true), color: .hex(color))
    }

    private func tabID(_ number: UInt8) -> TabID {
        TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0x6D, number)))
    }
}
