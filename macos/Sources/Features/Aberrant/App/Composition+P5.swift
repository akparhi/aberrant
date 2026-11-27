import AppKit
import Combine
import Foundation
import os
import AberrantCore
import AberrantUI
import SwiftUI

extension Composition {
    /// Wires pull requests: the GitHub service, the branch link triggers, the PRs area, the Changes block, pull
    /// request tabs, the tab strip's state colors, the sidebar chips, and a refresh of every open pull request when
    /// the app becomes active.
    func wireP5(documents: DocumentHost) {
        let service = GitHubPullRequestService()
        let host = PullRequestHost(service: service, store: store, theme: theme)
        documents.pullRequests = host
        host.$requests.map { $0.mapValues(\.summary.state) }.removeDuplicates().assign(to: &$pullRequestStates)
        host.$requests.combineLatest(store.$state.map(\.tabs).removeDuplicates())
            .map { requests, tabs in
                tabs.mapValues { AberrantCore.projectPullRequests($0).compactMap { requests[$0] } }
                    .filter { !$0.value.isEmpty }
            }
            .removeDuplicates()
            .assign(to: &$projectPullRequests)

        let triggers = BranchLinkTriggers(
            store: store, controller: controller, sync: BranchLinkSync(git: GitClient(), pullRequests: service)
        )
        effectObservers.append { if case .discard(let tab) = $0 { triggers.tabClosed(tab) } }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak host] _ in
            MainActor.assumeIsolated { host?.refreshAll() }
        }

        panelAreas.upper[.pullRequests] = { [store] context in
            AnyView(PullRequestsArea(store: store, host: host, context: context))
        }
        changesPullRequests = { [store] project in
            AnyView(ChangesPullRequests(store: store, host: host, project: project))
        }
    }
}

/// The app's `PullRequestService`, over the one transport that talks to GitHub. The queries already map a missing
/// pull request to `notFound` and a moved head to `headChanged`, so every other failure passes through.
struct GitHubPullRequestService: PullRequestService {
    private let core: GitHubPullRequestCoreQuery
    private let conversation: GitHubConversationQuery
    private let fileQueries: GitHubFileQueries
    private let comments: GitHubCommentMutations
    private let reviews: GitHubReviewMutations

    /// The transport reads `ABERRANT_GITHUB_API`, which points every scenario at the fixture server.
    init(transport: any GitHubTransporting = GitHubTransport(credentials: GitHubCredentials())) {
        core = GitHubPullRequestCoreQuery(transport: transport)
        conversation = GitHubConversationQuery(transport: transport)
        fileQueries = GitHubFileQueries(transport: transport)
        comments = GitHubCommentMutations(transport: transport)
        reviews = GitHubReviewMutations(transport: transport)
    }

    func pullRequest(_ ref: PullRequestRef) async throws -> PullRequest {
        try await core.pullRequest(ref)
    }

    func pullRequests(host: String, repo: String, headBranch: String) async throws -> [PullRequestSummary] {
        try await fileQueries.pullRequests(host: host, repo: repo, headBranch: headBranch)
    }

    func conversation(for ref: PullRequestRef) async throws -> [PullRequestComment] {
        try await conversation.comments(for: ref)
    }

    func files(for ref: PullRequestRef, headSHA: String, page: Int) async throws -> PullRequestFilePage {
        try await fileQueries.files(for: ref, headSHA: headSHA, page: page)
    }

    func patch(for ref: PullRequestRef, headSHA: String, path: RepoPath) async throws -> PullRequestPatch {
        try await fileQueries.patch(for: ref, headSHA: headSHA, path: path)
    }

    func comment(on ref: PullRequestRef, body: String) async throws -> PullRequestComment {
        try await comments.comment(on: ref, body: body)
    }

    func setViewed(_ viewed: Bool, for ref: PullRequestRef, headSHA: String, path: RepoPath) async throws {
        try await comments.setViewed(viewed, for: ref, headSHA: headSHA, path: path)
    }

    func readyForReview(_ ref: PullRequestRef) async throws {
        try await reviews.readyForReview(ref)
    }

    func approve(_ ref: PullRequestRef, expectedHead: String) async throws {
        try await reviews.approve(ref, expectedHead: expectedHead)
    }

    func merge(_ ref: PullRequestRef, method: PullRequestMergeMethod, expectedHead: String) async throws {
        try await reviews.merge(ref, method: method, expectedHead: expectedHead)
    }
}

/// Runs `BranchLinkSync` for the selected terminal tab when it is selected, when its directory changes and when its
/// worktree's HEAD changes (PLAN 1.8). It has no timer, and the sync asks GitHub only about an allowed host's remote.
@MainActor
private final class BranchLinkTriggers {
    private static let logger = Logger(subsystem: "aberrant", category: "branch-links")

    private let store: WorkspaceStore
    private let controller: AberrantWindowController
    private let sync: BranchLinkSync
    private var selected: TabID?
    private var directories: [AnyCancellable] = []
    private var head: (gitDirectory: URL, watch: Task<Void, Never>)?
    private var subscription: AnyCancellable?

    init(store: WorkspaceStore, controller: AberrantWindowController, sync: BranchLinkSync) {
        self.store = store
        self.controller = controller
        self.sync = sync
        // The sink runs before the store's effects, so a new tab's surfaces exist only on the next turn.
        subscription = store.$state.receive(on: DispatchQueue.main).sink { [weak self] in self?.selectionChanged($0) }
    }

    func tabClosed(_ tab: TabID) {
        Task { [sync] in await sync.remove(tab: tab) }
    }

    private func selectionChanged(_ state: WorkspaceState) {
        let tab = state.selectedProject.flatMap { project -> TabID? in
            guard let id = state.selectedTab[project],
                  case .terminal = state.tabs[project]?.first(where: { $0.id == id })?.content else { return nil }
            return id
        }
        guard tab != selected else { return }
        selected = tab
        directories = []
        head?.watch.cancel()
        head = nil
        guard let tab else { return }
        // yagni: splits added after selection are not observed; observe `focusedSurfaceDidChange` if that matters.
        directories = controller.host.surfaces(of: tab).map { surface in
            surface.$pwd.dropFirst().removeDuplicates().sink { [weak self] _ in self?.refresh() }
        }
        refresh()
    }

    private func refresh() {
        guard let tab = selected, let directory = focusedDirectory(of: tab) else { return }
        Task { [weak self, sync, store] in
            do {
                guard let command = try await sync.refresh(tab: tab, directory: directory) else { return }
                store.send(command)
            } catch {
                Self.logger.error("Branch link refresh failed: \(error.localizedDescription, privacy: .public)")
            }
            guard let self, selected == tab, let gitDirectory = Self.gitDirectory(containing: directory) else { return }
            watchHead(in: gitDirectory)
        }
    }

    private func focusedDirectory(of tab: TabID) -> URL? {
        let surfaces = controller.host.surfaces(of: tab)
        let focused = controller.focusedSurface.flatMap { surfaces.contains($0) ? $0 : nil } ?? surfaces.first
        return focused?.pwd.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Watches one git directory, the selected tab's, and refreshes only when the HEAD file's text changes.
    private func watchHead(in gitDirectory: URL) {
        guard head?.gitDirectory != gitDirectory else { return }
        head?.watch.cancel()
        head = nil
        let headFile = gitDirectory.appendingPathComponent("HEAD")
        guard let events = try? FileWatcher.changes(in: [gitDirectory]) else { return }
        let initial = try? String(contentsOf: headFile, encoding: .utf8)
        let watch = Task { [weak self] in
            var last = initial
            for await _ in events {
                let text = try? String(contentsOf: headFile, encoding: .utf8)
                guard text != last else { continue }
                last = text
                self?.refresh()
            }
        }
        head = (gitDirectory, watch)
    }

    /// The `.git` directory above `directory`, or the one a linked worktree's `.git` file names.
    private static func gitDirectory(containing directory: URL) -> URL? {
        var current = directory.standardizedFileURL
        while true {
            let dotGit = current.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return dotGit }
                guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
                      let line = text.split(separator: "\n").first, line.hasPrefix("gitdir: ") else { return nil }
                return URL(fileURLWithPath: String(line.dropFirst("gitdir: ".count)), relativeTo: current).standardizedFileURL
            }
            let parent = current.deletingLastPathComponent()
            guard parent.path != current.path else { return nil }
            current = parent
        }
    }
}

/// The PRs area: the active session's linked pull requests, or the viewer for the selected one.
private struct PullRequestsArea: View {
    private static let logger = Logger(subsystem: "aberrant", category: "pull-requests")

    @ObservedObject var store: WorkspaceStore
    let host: PullRequestHost
    let context: PanelAreaContext
    /// Non-nil while the link sheet is up.
    @State private var linkURL: String?
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let session = activeSession(store.state, context.project)
        let links = session.map(links(of:)) ?? []
        let selected = store.state.panels[context.project]?.selectedPullRequest.flatMap { ref in
            links.first { $0.ref == ref }
        }
        VStack(spacing: 0) {
            context.controls.panelHeaderRow()
            PanelLoader(isCollapsed: context.isCollapsed) {
                if let selected, let session {
                    VStack(spacing: 0) {
                        backButton
                        PullRequestViewer(model: host.model(for: selected.ref)) {
                            NSWorkspace.shared.open(selected.url)
                        } onPopOut: { request in
                            popOut(request, from: session)
                        } onFix: { check in
                            fix(check, of: selected.ref)
                        }
                    }
                } else {
                    PullRequestList(host: host, links: links, selected: selectedTabPullRequest) {
                        store.send(.selectPullRequest(context.project, $0))
                    } onLink: {
                        linkURL = ""
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { linkURL != nil }, set: { if !$0 { linkURL = nil } })) {
            LinkPullRequestSheet(url: linkURL ?? "") {
                linkURL = $0
            } onLink: { url in
                link(url, to: session)
                linkURL = nil
            } onCancel: {
                linkURL = nil
            }
            .environment(\.chromeTheme, chrome)
        }
    }

    private var selectedTabPullRequest: PullRequestRef? {
        guard let id = store.state.selectedTab[context.project],
              case .pullRequest(let ref) = store.tab(id)?.content else { return nil }
        return ref
    }

    /// The viewer has no way back of its own.
    private var backButton: some View {
        Button {
            store.send(.selectPullRequest(context.project, nil))
        } label: {
            Label("All pull requests", systemImage: "chevron.left")
                .textStyle(.detail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        .padding(.horizontal, 12)
        .frame(height: 24)
    }

    private func links(of session: TabID) -> [PullRequestLink] {
        guard case .terminal(let terminal) = store.tab(session)?.content else { return [] }
        return terminal.pullRequests
    }

    private func link(_ url: URL, to session: TabID?) {
        guard let session, let ref = PullRequestRef(parsing: url.absoluteString) else { return }
        store.send(.linkPullRequest(session, PullRequestLink(ref: ref, url: url, source: .manual)))
    }

    private func fix(_ check: PullRequestCheck, of ref: PullRequestRef) {
        guard let claude = store.config.launchers.first(where: { $0.run.contains("{claude.flags}") }) else {
            Self.logger.error("No Claude launcher to fix \(check.name, privacy: .public)")
            return
        }
        let session = TerminalSession(launcher: claude.id, initialPrompt: check.fixPrompt(for: ref))
        store.send(.newTab(context.project, .terminal(session), id: TabID(rawValue: UUID())))
    }

    /// Moves the viewer into a pinned tab tied to the session; the strip reads the title as "#N · title".
    private func popOut(_ request: PullRequest, from session: TabID) {
        let project = context.project
        let content = TabContent.pullRequest(request.summary.ref)
        store.send(.open(project, content, pin: true, origin: session))
        if let tab = store.state.tabs[project]?.first(where: { $0.content == content }) {
            store.send(.renameTab(tab.id, request.summary.title))
        }
        store.send(.selectPullRequest(project, nil))
    }
}

/// Redraws the rows as their pull requests load.
private struct PullRequestList: View {
    @ObservedObject var host: PullRequestHost
    let links: [PullRequestLink]
    let selected: PullRequestRef?
    let onSelect: (PullRequestRef) -> Void
    let onLink: () -> Void

    var body: some View {
        PRListView(links: links, requests: host.requests, selected: selected, onSelect: onSelect, onLink: onLink)
    }
}

/// The active session's pull requests atop the Changes list (PLAN 1.8); a row opens the viewer in the PRs area.
private struct ChangesPullRequests: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var host: PullRequestHost
    let project: ProjectID

    var body: some View {
        ForEach(links, id: \.ref) { link in
            if let request = host.requests[link.ref] {
                ChangesPRHeaderView(request: request) {
                    store.send(.setUpperMode(project, .pullRequests))
                    store.send(.selectPullRequest(project, link.ref))
                } onOpenOnGitHub: {
                    NSWorkspace.shared.open(link.url)
                }
            }
        }
    }

    private var links: [PullRequestLink] {
        guard let session = activeSession(store.state, project),
              case .terminal(let terminal) = store.tab(session)?.content else { return [] }
        return terminal.pullRequests
    }
}
