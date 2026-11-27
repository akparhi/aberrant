import Combine
import Foundation
import os
import AberrantCore
import AberrantUI
import SwiftUI

extension Composition {
    /// Wires the Files and Changes areas to each project's tree and git status, publishes the Changes count, and
    /// tells the document host when a project's files change on disk.
    func wireP3(documents: DocumentHost) {
        let projects = WatchedProjects(store: store, areas: panelAreas) { documents.filesChanged(under: $0) }

        panelAreas.upper[.files] = { [store] context in
            AnyView(FilesArea(store: store, files: projects.files(for: context.project), context: context))
        }
        panelAreas.upper[.changes] = { [unowned self, store] context in
            AnyView(ChangesArea(store: store, files: projects.files(for: context.project), context: context,
                                pullRequests: changesPullRequests(context.project)))
        }
        effectObservers.append { effect in
            guard case .setStaged(let project, let changes, let staged) = effect else { return }
            projects.files(for: project)?.setStaged(changes, staged: staged)
        }
    }
}

/// The projects whose files are watched. A project is watched while its panel is open or it has a file or diff tab,
/// so a project nobody looks at costs no watcher and no git process.
@MainActor
private final class WatchedProjects {
    private let store: WorkspaceStore
    private let areas: PanelAreas
    private let onDiskChange: (URL) -> Void
    private var watched: [ProjectID: ProjectFiles] = [:]
    private var subscription: AnyCancellable?

    init(store: WorkspaceStore, areas: PanelAreas, onDiskChange: @escaping (URL) -> Void) {
        self.store = store
        self.areas = areas
        self.onDiskChange = onDiskChange
        subscription = store.$state.sink { [weak self] in self?.sync($0) }
    }

    /// The panel can draw a project before the state change that opened it reaches `sync`.
    func files(for project: ProjectID) -> ProjectFiles? {
        if let files = watched[project] { return files }
        guard let root = store.state.projects.first(where: { $0.id == project })?.cwd else { return nil }
        return start(project, root: root)
    }

    private func sync(_ state: WorkspaceState) {
        var needed: [ProjectID: URL] = [:]
        for project in state.projects where Self.needsFiles(project.id, state) { needed[project.id] = project.cwd }
        for (id, files) in watched where needed[id] != files.root {
            files.stop()
            watched[id] = nil
            areas.changedFileCount[id] = nil
        }
        for (id, root) in needed where watched[id] == nil { _ = start(id, root: root) }
    }

    private func start(_ project: ProjectID, root: URL) -> ProjectFiles {
        let files = ProjectFiles(root: root, git: GitClient()) { [weak self] count in
            if self?.areas.changedFileCount[project] != count { self?.areas.changedFileCount[project] = count }
        } onDiskChange: { [onDiskChange] in onDiskChange(root) }
        watched[project] = files
        return files
    }

    private static func needsFiles(_ project: ProjectID, _ state: WorkspaceState) -> Bool {
        state.panels[project]?.isOpen == true || (state.tabs[project] ?? []).contains {
            switch $0.content {
            case .file, .diff: true
            case .terminal, .pullRequest: false
            }
        }
    }
}

private struct FilesArea: View {
    @ObservedObject var store: WorkspaceStore
    let files: ProjectFiles?
    let context: PanelAreaContext

    var body: some View {
        if let files, !context.isCollapsed {
            FilesTree(store: store, files: files, context: context)
        } else {
            context.controls.panelHeaderRow()
        }
    }
}

private struct FilesTree: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var files: ProjectFiles
    let context: PanelAreaContext

    var body: some View {
        FileTreeView(model: files.tree, project: context.project, status: files.treeStatus,
                     modeControls: context.controls, editorButton: editorButton, selected: selectedFile, send: { store.send($0) })
            .id(context.project)
    }

    private var editorButton: AnyView? {
        store.state.projects.first { $0.id == context.project }.map { AnyView(OpenProjectInEditorButton(root: $0.cwd)) }
    }

    private var selectedFile: RepoPath? {
        guard case .file(let path) = selectedContent(store.state, context.project) else { return nil }
        return path
    }
}

private struct ChangesArea: View {
    @ObservedObject var store: WorkspaceStore
    let files: ProjectFiles?
    let context: PanelAreaContext
    let pullRequests: AnyView

    var body: some View {
        VStack(spacing: 0) {
            context.controls.panelHeaderRow()
            PanelLoader(isCollapsed: context.isCollapsed) {
                if let files {
                    ChangesBody(store: store, files: files, project: context.project, staging: files.staging,
                                pullRequests: pullRequests)
                }
            }
        }
    }
}

private struct ChangesBody: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var files: ProjectFiles
    let project: ProjectID
    @ObservedObject var staging: StagingFeedback
    let pullRequests: AnyView
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        Group {
            switch files.changes {
            case .loading:
                Color.clear
            case .notRepository:
                message("Not a git repository")
            case .failed:
                message("Couldn’t read changes")
            case .loaded(let worktree, let status):
                ChangesListView(
                    worktree: worktree, status: status, selection: selectedContent(store.state, project),
                    onOpenDiff: { store.send(.open(project, .diff($0, staged: $1), pin: false, origin: nil)) },
                    onSetStaged: { store.send(.setStaged(project, $0, staged: $1)) },
                    stageError: staging.message, pullRequest: { pullRequests }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.surface.swiftUIColor)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .textStyle(.tab)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(8)
    }
}

/// The content of the project's selected tab, which the tree and the Changes list highlight.
@MainActor
private func selectedContent(_ state: WorkspaceState, _ project: ProjectID) -> AberrantCore.TabContent? {
    guard let id = state.selectedTab[project] else { return nil }
    return state.tabs[project]?.first { $0.id == id }?.content
}
