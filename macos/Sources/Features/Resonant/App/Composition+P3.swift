import Combine
import Foundation
import os
import ResonantCore
import ResonantUI
import SwiftUI

extension Composition {
    /// Wires the Files and Changes areas to each project's tree and git status, publishes the Changes count, and
    /// tells the document host when a project's files change on disk.
    func wireP3(documents: DocumentHost) {
        let projects = WatchedProjects(store: store, areas: panelAreas) { documents.filesChanged(under: $0) }

        panelAreas.upper[.files] = { [store] context in
            AnyView(FilesArea(store: store, files: projects.files(for: context.project), context: context))
        }
        panelAreas.upper[.changes] = { [store] context in
            AnyView(ChangesArea(store: store, files: projects.files(for: context.project), context: context))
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

/// One project's file tree and git status, refreshed whenever its files or its git index, HEAD or refs change.
@MainActor
private final class ProjectFiles: ObservableObject {
    enum Changes {
        case loading
        case notRepository
        case loaded(GitWorktree, GitStatus)
        case failed
    }

    private static let logger = Logger(subsystem: "resonant", category: "changes")

    let root: URL
    let tree: FileTreeModel
    @Published private(set) var changes = Changes.loading
    /// The status in `changes` with paths relative to the project, for the tree's badges.
    @Published private(set) var treeStatus = GitStatus(staged: [], unstaged: [])
    private let git: any GitService
    private let publishCount: (Int?) -> Void
    private var watch: Task<Void, Never>?

    init(root: URL, git: any GitService, publishCount: @escaping (Int?) -> Void, onDiskChange: @escaping () -> Void) {
        self.root = root
        self.git = git
        self.publishCount = publishCount
        let tree = FileTreeModel(root: root)
        self.tree = tree
        watch = Task { [weak self] in
            // Watching starts before the first status read, so a change during that read still arrives.
            let gitPaths = await Self.gitPaths(containing: root, git: git)
            let events = (try? FileWatcher.changes(in: [root] + gitPaths.watched, excluding: gitPaths.excluded))
                ?? (try? FileWatcher.changes(in: [root]))
            await self?.refresh()
            guard let events else { return }
            for await change in events {
                onDiskChange()
                await tree.diskChanged(change)
                await self?.refresh()
            }
        }
    }

    func stop() {
        watch?.cancel()
    }

    /// Updates the index, then reads the status again rather than waiting for the watcher to see the index change.
    func setStaged(_ changes: [GitChange], staged: Bool) {
        Task { [weak self, git, root] in
            do {
                if let worktree = try await git.worktree(containing: root) {
                    try await git.setStaged(changes, staged: staged, in: worktree)
                }
            } catch {
                Self.logger.error("git \(staged ? "stage" : "unstage") failed: \(String(describing: error))")
            }
            await self?.refresh()
        }
    }

    private func refresh() async {
        do {
            guard let worktree = try await git.worktree(containing: root) else {
                treeStatus = GitStatus(staged: [], unstaged: [])
                changes = .notRepository
                return publishCount(nil)
            }
            let status = try await git.status(in: worktree)
            guard !Task.isCancelled else { return }
            treeStatus = projectRelative(status, worktree: worktree)
            changes = .loaded(worktree, status)
            publishCount(Set((status.staged + status.unstaged).map(\.path)).count)
        } catch {
            guard !Task.isCancelled else { return }
            treeStatus = GitStatus(staged: [], unstaged: [])
            changes = .failed
            publishCount(nil)
        }
    }
}

extension ProjectFiles {
    /// Where staging, commits and checkouts land. A linked worktree keeps its index and HEAD outside the project, and
    /// a project below the repository root has none of git's files inside it. Objects never change the status, and
    /// fetches and gc write many.
    fileprivate static func gitPaths(
        containing root: URL, git: any GitService
    ) async -> (watched: [URL], excluded: [URL]) {
        guard let worktree = try? await git.worktree(containing: root) else { return ([], []) }
        let common = worktree.commonDirectory
        return ([worktree.gitDirectory, common?.appendingPathComponent("refs", isDirectory: true),
                 common?.appendingPathComponent("packed-refs", isDirectory: false)].compactMap { $0 },
                [common?.appendingPathComponent("objects", isDirectory: true)].compactMap { $0 })
    }

    /// Git paths are relative to the worktree, and the tree's to the project, which can sit below the worktree root.
    fileprivate func projectRelative(_ status: GitStatus, worktree: GitWorktree) -> GitStatus {
        guard let base = realPath(worktree.root), let project = realPath(root), project.hasPrefix(base + "/") else {
            return status
        }
        let prefix = String(project.dropFirst(base.count + 1)) + "/"
        func rebase(_ changes: [GitChange]) -> [GitChange] {
            changes.compactMap { change in
                guard change.path.rawValue.hasPrefix(prefix) else { return nil }
                let path = RepoPath(rawValue: String(change.path.rawValue.dropFirst(prefix.count)))
                return GitChange(path: path, kind: change.kind, lineCounts: change.lineCounts)
            }
        }
        return GitStatus(staged: rebase(status.staged), unstaged: rebase(status.unstaged))
    }

    /// `realpath` rather than `resolvingSymlinksInPath`, which drops `/private` and would not match git's paths.
    private func realPath(_ url: URL) -> String? {
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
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
        if case .loading = files.changes {
            context.controls.panelHeaderRow()
                .frame(maxHeight: .infinity, alignment: .top)
        } else {
            FileTreeView(model: files.tree, project: context.project, status: files.treeStatus,
                         modeControls: context.controls, selected: selectedFile, send: { store.send($0) })
                .id(context.project)
        }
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

    var body: some View {
        VStack(spacing: 0) {
            context.controls.panelHeaderRow()
            PanelLoader(isCollapsed: context.isCollapsed) {
                if let files {
                    ChangesBody(store: store, files: files, project: context.project)
                }
            }
        }
    }
}

private struct ChangesBody: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var files: ProjectFiles
    let project: ProjectID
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
                    onSetStaged: { store.send(.setStaged(project, $0, staged: $1)) }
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
private func selectedContent(_ state: WorkspaceState, _ project: ProjectID) -> ResonantCore.TabContent? {
    guard let id = state.selectedTab[project] else { return nil }
    return state.tabs[project]?.first { $0.id == id }?.content
}
