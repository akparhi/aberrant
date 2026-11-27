import Foundation
import AberrantCore
import Testing

@Suite struct Contracts {
    @Suite struct Workspace {
        @Test func fixturesHaveValidSelectionAndOrigins() throws {
            let empty = WorkspaceFixtures.empty
            #expect(empty.projects.isEmpty)
            #expect(empty.selectedProject == nil)

            let emptyProject = WorkspaceFixtures.emptyProject
            #expect(emptyProject.selectedProject == WorkspaceFixtures.docs.id)
            #expect(emptyProject.tabs[WorkspaceFixtures.docs.id, default: []].isEmpty)

            let state = WorkspaceFixtures.populated
            let project = try #require(state.selectedProject)
            let selected = try #require(state.selectedTab[project])
            let tabs = try #require(state.tabs[project])
            let file = try #require(tabs.first { $0.id == selected })
            guard case .file = file.content else {
                Issue.record("The populated workspace should select a file tab.")
                return
            }
            #expect(file.hasUnsavedEdits && !file.isPreview)
            #expect(tabs.filter(\.isPreview).count == 1)
            let terminal = try #require(tabs.first { $0.id == file.origin })
            guard case .terminal(let session) = terminal.content else {
                Issue.record("The selected file should lead back to a terminal session.")
                return
            }
            #expect(Set(session.agents.map(\.key)).count == 2)
            #expect(Set(session.agents.map { $0.activity.status }) == [.working, .needsInput])
            #expect(state.panels[project]?.selectedPullRequest == session.pullRequests.first?.ref)
            #expect(session.dismissedPullRequests.isDisjoint(with: session.pullRequests.map(\.ref)))
            #expect(tabs.contains { $0.content == .pullRequest(WorkspaceFixtures.pullRequest) })
        }

        @Test func menuAndPaletteCanResolveConfiguredLaunchers() throws {
            let config = WorkspaceFixtures.config
            let commands = AberrantCommand.all(in: config)
            #expect(Set(commands.map(\.id)).count == commands.count)
            for launcher in config.launchers {
                let command = try #require(commands.first { $0 == .launch(launcher.id) })
                #expect(config.shortcuts[command.id] != nil)
            }
        }

        @Test func publicSignaturesCompile() throws {
            var state = WorkspaceFixtures.populated
            let project = WorkspaceFixtures.aberrant.id
            let tab = try #require(state.tabs[project]?.first?.id)
            let path = RepoPath(rawValue: "Sources/Workspace.swift")
            let ref = WorkspaceFixtures.pullRequest
            let url = try #require(URL(string: "https://github.com/example/aberrant/pull/1287"))
            let link = PullRequestLink(ref: ref, url: url, source: .manual)
            let key = AgentKey(rawValue: "2468:1800000000")
            let agent = AgentInstance(key: key, agent: "claude", generation: 2)
            let commands: [WorkspaceCommand] = [
                .configReloaded(WorkspaceFixtures.config), .selectProject(project),
                .newTab(project, .terminal(TerminalSession()), id: TabID(rawValue: UUID())),
                .open(project, .diff(path, staged: true), pin: false, origin: tab),
                .pinTab(tab), .setUnsavedEdits(tab, true), .selectTab(tab), .closeTab(tab, discardEdits: true),
                .closeOtherTabs(tab), .closeTabsToRight(tab), .moveTab(tab, toIndex: 0), .renameTab(tab, nil),
                .signal(tab, nil, .bell), .signal(tab, key, .turnFinished), .agentEvent(tab, .started(agent)),
                .agentEvent(tab, .cleared(agent)), .agentEvent(tab, .ended(key, generation: 2)),
                .linkPullRequest(tab, link), .unlinkPullRequest(tab, ref, byUser: true), .syncBranchLinks(tab, []),
                .setPanelOpen(project, true), .setUpperMode(project, .changes),
                .setPanelSplit(project, 0.6), .setPanelWidth(project, 320),
                .selectPullRequest(project, ref), .removeProject(project),
                .toggleSidebar, .setTheme(WorkspaceFixtures.noctis), .cycleTheme
            ]
            let _: [Effect] = [.materialize(tab), .discard(tab), .show(tab), .confirmDiscardEdits(tab),
                               .applyTheme(state.theme), .notify(tab, title: "Done", body: "Tests passed"), .persist,
                               .forgetProject(URL(fileURLWithPath: "/tmp"))]
            let _: (Activity, StatusSignal, Bool) -> Activity = reduce(_:_:visible:)
            let _: ([Tab]) -> AgentStatus = projectStatus
            let _: ([Tab]) -> [PullRequestRef] = projectPullRequests
            let _: (WorkspaceState, ProjectID) -> TabID? = activeSession
            let _: (WorkspaceState, ProjectID) -> [UpperMode] = availableUpperModes
            for command in commands {
                let _: [Effect] = reduce(&state, command)
            }
        }
    }
}
