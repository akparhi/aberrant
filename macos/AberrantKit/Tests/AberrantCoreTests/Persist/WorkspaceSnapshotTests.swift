import Foundation
import AberrantCore
import Testing

struct WorkspaceSnapshotTests {
    private let project = WorkspaceFixtures.aberrant.id
    private let otherProject = WorkspaceFixtures.docs.id

    @Test func restoresAllTabKindsAndOnlyDurableState() throws {
        try withSnapshotURL { url in
            var workspace = WorkspaceFixtures.populated
            var tabs = try #require(workspace.tabs[project])
            guard case .terminal(var session) = tabs[0].content else {
                Issue.record("Expected a launcher session in the workspace fixture")
                return
            }
            let agentSessionID = try #require(session.agents.first?.sessionID)
            session.passive = Activity(status: .working, unread: true, detail: "Transient status")
            tabs[0].content = .terminal(session)
            tabs[3].content = .diff(RepoPath(rawValue: "Sources/Workspace.swift"), staged: true)
            workspace.tabs[project] = tabs
            workspace.panels[project] = PanelState(
                isOpen: true, upper: .pullRequests, lower: .notes, collapsed: [.lower], split: 0.43, width: 410,
                selectedPullRequest: WorkspaceFixtures.pullRequest
            )
            workspace.panels[otherProject] = PanelState(upper: .changes, collapsed: [.upper], split: 0.72)
            workspace.sidebarCollapsed = true
            try WorkspaceSnapshot(workspace).write(to: url)

            let configured = WorkspaceState(
                projects: workspace.projects, selectedProject: otherProject, theme: WorkspaceFixtures.noctis
            )
            let snapshot = try #require(try WorkspaceSnapshot.load(from: url))
            let restored = snapshot.restore(into: configured)
            session.agents = []
            session.passive = Activity()
            tabs[0].content = .terminal(session)
            tabs[2].hasUnsavedEdits = false

            #expect(restored.tabs[project] == tabs)
            #expect(restored.selectedProject == project)
            #expect(restored.selectedTab == workspace.selectedTab)
            #expect(restored.panels == workspace.panels)
            #expect(restored.sidebarCollapsed)
            #expect(restored.theme == configured.theme)
            let json = try String(contentsOf: url, encoding: .utf8)
            #expect(!json.contains("Transient status"))
            #expect(!json.contains(agentSessionID))
        }
    }

    @Test func skipsUnknownTabKindAndRepairsSelection() throws {
        try withSnapshotURL { url in
            let workspace = WorkspaceFixtures.populated
            try WorkspaceSnapshot(workspace).write(to: url)
            let current = try String(contentsOf: url, encoding: .utf8)
            let future = current.replacingOccurrences(of: #""kind":"file""#, with: #""kind":"browser""#)
            #expect(future != current)
            try Data(future.utf8).write(to: url)

            let snapshot = try #require(try WorkspaceSnapshot.load(from: url))
            let restored = snapshot.restore(into: WorkspaceState(projects: workspace.projects, theme: workspace.theme))
            let tabs = try #require(workspace.tabs[project])
            #expect(restored.tabs[project]?.map(\.id) == tabs.filter { $0.id != workspace.selectedTab[project] }.map(\.id))
            #expect(restored.selectedTab[project] == tabs.first?.id)
        }
    }

    @Test func missingTruncatedAndUnsupportedFilesHaveNoSnapshot() throws {
        try withSnapshotURL { url in
            #expect(try WorkspaceSnapshot.load(from: url) == nil)
            try WorkspaceSnapshot(WorkspaceFixtures.populated).write(to: url)
            let valid = try Data(contentsOf: url)
            try valid.dropLast().write(to: url)
            #expect(try WorkspaceSnapshot.load(from: url) == nil)
            try Data(#"{"version":999,"projects":{},"sidebarCollapsed":false}"#.utf8).write(to: url)
            #expect(try WorkspaceSnapshot.load(from: url) == nil)
        }
    }

    @Test func restoreAndOverwriteRespectCurrentConfiguration() throws {
        try withSnapshotURL { url in
            let workspace = WorkspaceFixtures.populated
            try WorkspaceSnapshot(workspace).write(to: url)
            let configured = WorkspaceFixtures.emptyProject
            let first = try #require(try WorkspaceSnapshot.load(from: url)).restore(into: configured)
            #expect(first.tabs[project] == nil)
            #expect(first.selectedProject == otherProject)

            try WorkspaceSnapshot(configured).write(to: url)
            let second = try #require(try WorkspaceSnapshot.load(from: url)).restore(
                into: WorkspaceState(projects: workspace.projects, theme: workspace.theme)
            )
            #expect(second.tabs[project] == nil)
            #expect(second.selectedProject == otherProject)
        }
    }

    private func withSnapshotURL(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root.appendingPathComponent("workspace.json"))
    }
}
