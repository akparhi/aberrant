import ResonantCore
import SwiftUI

extension GalleryScene {
    /// Frame yoMDo: the add-project popover open over the main window, for `resonant/scripts/parity.ts`. The rail
    /// variant hangs the same popover from the collapsed rail's +.
    static let addProjectScenes: [GalleryScene] = [
        GalleryScene("add-project", size: CGSize(width: 1440, height: 900)) { theme in
            AddProjectWindow(theme: theme, collapsed: false)
        },
        GalleryScene("add-project-rail", size: CGSize(width: 1000, height: 600)) { theme in
            AddProjectWindow(theme: theme, collapsed: true)
        },
    ]
}

private struct AddProjectWindow: View {
    let theme: GalleryTheme
    let collapsed: Bool

    var body: some View {
        let projects = [
            project("context-engineering", "Projects/Home", color: "#C08AE0"),
            project("athena-web", "Projects", color: "#5B7FC9"),
            project("workspace", "Projects/Alaan", color: "#FF4D4F"),
        ]
        let candidates = [
            project("live-trade", "Projects", color: "#A8C266"),
            project("Samsung", "Projects", color: "#5B7FC9"),
        ]
        WorkspaceRootView(
            state: state(projects), config: WorkspaceFixtures.config,
            addingProjectOver: candidates, highlighting: candidates[0].id,
            content: { Color.clear }, panel: { EmptyView() }
        )
    }

    /// The mock's rows: context-engineering working on 3 tabs, athena-web needs input on 2, workspace idle on 1.
    private func state(_ projects: [Project]) -> WorkspaceState {
        let rows: [(AgentStatus, [String?])] = [
            (.working, ["Claude · plan", "Codex · review", nil]), (.needsInput, [nil, nil]), (.idle, [nil]),
        ]
        var tabs: [ProjectID: [ResonantCore.Tab]] = [:]
        for (index, (status, titles)) in rows.enumerated() {
            let project = projects[index].id
            tabs[project] = titles.enumerated().map { position, title in
                let number = UInt8(index * 4 + position + 1)
                let agents = position == 0 && status != .idle ? [AgentInstance(
                    key: AgentKey(rawValue: "\(number):1"), agent: "claude", generation: 1, sessionID: "mock-\(number)",
                    activity: Activity(status: status)
                )] : []
                let launcher = [WorkspaceFixtures.claude.id, WorkspaceFixtures.codex.id].dropFirst(position).first
                return ResonantCore.Tab(
                    id: TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0xAD, number))),
                    project: project,
                    content: .terminal(TerminalSession(launcher: title == nil ? nil : launcher, agents: agents)),
                    titleOverride: title
                )
            }
        }
        let selected = projects[0].id
        var state = WorkspaceState(
            projects: projects, tabs: tabs, selectedProject: selected,
            selectedTab: [selected: tabs[selected]?.first?.id].compactMapValues { $0 },
            panels: [selected: PanelState(isOpen: false)],
            theme: theme == .oldestHouse ? WorkspaceFixtures.oldestHouse : WorkspaceFixtures.noctis
        )
        state.sidebarCollapsed = collapsed
        return state
    }

    private func project(_ name: String, _ parent: String, color: String) -> Project {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        return Project(id: ProjectID(rawValue: name.lowercased()), name: name,
                       cwd: home.appendingPathComponent("\(parent)/\(name)", isDirectory: true), color: .hex(color))
    }
}
