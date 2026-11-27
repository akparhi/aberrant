import Foundation
import AberrantCore
import SwiftUI

/// Scenes whose fixture text matches a mock frame in `design/aberrant.pen`, for `aberrant/scripts/parity.ts`.
extension GalleryScene {
    public static let mockScenes: [GalleryScene] = [
        GalleryScene("mock-main", size: CGSize(width: 1440, height: 900)) { theme in
            MockMainWindow(theme: theme)
        },
        GalleryScene("mock-theme-switch", size: CGSize(width: 1440, height: 900)) { theme in
            MockMainWindow(theme: theme, showsThemeHUD: true)
        }
    ]
}

/// Frames z7betm (Oldest House) and c4F9HF (Noctis): five projects, three tabs, no panel.
/// c4F9HF also shows the theme HUD, which `showsThemeHUD` holds open.
private struct MockMainWindow: View {
    let theme: GalleryTheme
    var showsThemeHUD = false

    var body: some View {
        WorkspaceRootView(
            state: state, config: WorkspaceFixtures.config, dispatch: { _ in }, onCommand: { _ in },
            showsThemeHUD: showsThemeHUD, content: { Color.clear }, panel: { EmptyView() }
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
            tabs: [selected: tabs].merging(otherTabs(projects)) { current, _ in current },
            selectedProject: selected,
            selectedTab: [selected: tabs[0].id],
            panels: [selected: PanelState(isOpen: false)],
            theme: ThemeCatalog.defaults.first { $0.ghostty == theme.name } ?? WorkspaceFixtures.noctis,
            themes: ThemeCatalog.defaults
        )
    }

    /// The other rows' activity in the mock: athena-web needs input on 2 tabs, workspace idle on 1, live-trade working on 2,
    /// Samsung idle on 1.
    private func otherTabs(_ projects: [Project]) -> [ProjectID: [AberrantCore.Tab]] {
        let rows: [(Int, AgentStatus, Int)] = [(1, .needsInput, 2), (2, .idle, 1), (3, .working, 2), (4, .idle, 1)]
        return Dictionary(uniqueKeysWithValues: rows.map { index, status, count in
            let project = projects[index].id
            let tabs = (0..<count).map { position -> AberrantCore.Tab in
                let next = UInt8(10 + index * 2 + position)
                let agents = position == 0 && status != .idle ? [AgentInstance(
                    key: AgentKey(rawValue: "\(next):1"), agent: "claude", generation: 1, sessionID: "mock-\(next)",
                    activity: Activity(status: status)
                )] : []
                return AberrantCore.Tab(id: tabID(next), project: project, content: .terminal(TerminalSession(agents: agents)))
            }
            return (project, tabs)
        })
    }

    private func project(_ name: String, color: String) -> Project {
        Project(id: ProjectID(rawValue: name), name: name,
                cwd: URL(fileURLWithPath: "/workspace/\(name)", isDirectory: true), color: .hex(color))
    }

    private func tabID(_ number: UInt8) -> TabID {
        TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0x6D, number)))
    }
}
