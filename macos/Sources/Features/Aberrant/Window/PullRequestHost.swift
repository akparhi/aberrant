import AppKit
import Combine
import os
import AberrantCore
import AberrantUI
import SwiftUI

/// Owns one `PullRequestViewModel` per pull request a session links, a panel selects or a tab shows, so the sidebar
/// chips, the PRs list and the Changes block have each one's title and checks. Only the panel's selected pull
/// request and pull request tabs keep comments, files and diffs; the next state change releases them from the
/// rest. It also shows pull request tabs in the content slot.
@MainActor
final class PullRequestHost: ObservableObject, ContentSlot {
    /// The loaded pull requests, which the list rows and the tab strip's state colors read.
    @Published private(set) var requests: [PullRequestRef: PullRequest] = [:]

    private let service: any PullRequestService
    private let store: WorkspaceStore
    private let theme: ThemeObserver
    private var models: [PullRequestRef: PullRequestViewModel] = [:]
    private var subscription: AnyCancellable?
    private lazy var slot = EmptyContentSlot { [unowned self] in tabView($0) }

    init(service: any PullRequestService, store: WorkspaceStore, theme: ThemeObserver) {
        self.service = service
        self.store = store
        self.theme = theme
        subscription = store.$state.sink { [weak self] in self?.sync($0) }
    }

    /// The live model for `ref`, created and loaded on first use. A view can ask before `sync` sees the state
    /// that shows it.
    func model(for ref: PullRequestRef) -> PullRequestViewModel {
        if let model = models[ref] { return model }
        let model = PullRequestViewModel(ref: ref, service: service)
        model.onLoad = { [weak self, weak model] request in
            guard let self, let model, models[ref] === model else { return }
            requests[ref] = request
        }
        models[ref] = model
        model.load()
        return model
    }

    /// The store skips a pull request it revalidated in the last 30 seconds.
    func refreshAll() {
        for model in models.values { model.refresh() }
    }

    func show(_ tab: TabID, in container: NSView) {
        slot.show(tab, in: container)
    }

    func hide(_ tab: TabID) {
        slot.hide(tab)
    }

    private func sync(_ state: WorkspaceState) {
        let detailed = Self.detailed(in: state)
        let kept = detailed.union(state.projects.flatMap { projectPullRequests(state.tabs[$0.id] ?? []) })
        models = models.filter { kept.contains($0.key) }
        for ref in kept where models[ref] == nil { _ = model(for: ref) }
        for (ref, model) in models where !detailed.contains(ref) { model.releaseDetails() }
        let requests = requests.filter { kept.contains($0.key) }
        if requests.count != self.requests.count { self.requests = requests }
    }

    /// The pull requests a viewer or a tab shows in full.
    private static func detailed(in state: WorkspaceState) -> Set<PullRequestRef> {
        var refs: Set<PullRequestRef> = []
        for project in state.projects {
            for tab in state.tabs[project.id] ?? [] {
                if case .pullRequest(let ref) = tab.content { refs.insert(ref) }
            }
            if let selected = state.panels[project.id]?.selectedPullRequest { refs.insert(selected) }
        }
        return refs
    }

    private func tabView(_ tab: TabID) -> NSView {
        guard case .pullRequest(let ref) = store.tab(tab)?.content else { return ContentPlaceholderView() }
        return NSHostingView(rootView: PullRequestTabView(model: model(for: ref), theme: theme))
    }
}

/// One pull request as the viewer and its tab show it, pinned to the head SHA it loaded. Comments and files load
/// when a viewer first shows the pull request, and again after "Load new commits"; a diff loads when its file
/// is expanded.
@MainActor
final class PullRequestViewModel: ObservableObject {
    enum Phase {
        case loading
        case loaded(PullRequest)
        case failed(String)
    }

    private static let logger = Logger(subsystem: "aberrant", category: "pull-requests")

    let ref: PullRequestRef
    @Published private(set) var phase = Phase.loading
    @Published private(set) var hasNewCommits = false
    @Published private(set) var comments: [PullRequestComment] = []
    @Published private(set) var files: [PullRequestFile] = []
    @Published private(set) var nextPage: Int? = 1
    /// Diffs of the files the user expanded, and no others.
    @Published private(set) var patches: [RepoPath: PullRequestPatch] = [:]
    @Published private(set) var selectedFile: RepoPath?
    var onLoad: (PullRequest) -> Void = { _ in }

    private let service: any PullRequestService
    private var store: PullRequestStore
    /// The head the comments and files belong to.
    private var detailsHead: String?
    private var isLoadingPage = false

    init(ref: PullRequestRef, service: any PullRequestService) {
        self.ref = ref
        self.service = service
        store = Self.makeStore(ref, service)
    }

    var pullRequest: PullRequest? {
        if case .loaded(let request) = phase { request } else { nil }
    }

    func load() {
        revalidate { try await $0.load() }
    }

    func refresh() {
        revalidate { try await $0.refresh() }
    }

    func loadNewCommits() {
        revalidate { await $0.loadNewCommits() }
    }

    /// Loads the conversation and the first page of files for the pinned head, once per head.
    func loadDetails() {
        guard let head = pullRequest?.headSHA, detailsHead != head else { return }
        releaseDetails()
        detailsHead = head
        Task {
            do {
                let comments = try await service.conversation(for: ref)
                if detailsHead == head { self.comments = comments }
            } catch {
                Self.logger.error("Conversation failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        loadMore()
    }

    /// Drops the conversation, files and diffs; the next viewer to show this pull request loads them again.
    func releaseDetails() {
        guard detailsHead != nil else { return }
        detailsHead = nil
        comments = []
        files = []
        nextPage = 1
        patches = [:]
        selectedFile = nil
    }

    func loadMore() {
        guard let head = detailsHead, let page = nextPage, !isLoadingPage else { return }
        isLoadingPage = true
        Task {
            defer { isLoadingPage = false }
            do {
                let result = try await service.files(for: ref, headSHA: head, page: page)
                guard detailsHead == head else { return }
                files += result.files
                nextPage = result.nextPage
            } catch {
                Self.logger.error("Files failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Opens the first file's diff when nothing is selected yet, so a Code view never opens on a blank diff.
    func expandFirstFile() {
        if selectedFile == nil, let first = files.first { expand(first) }
    }

    func expand(_ file: PullRequestFile) {
        selectedFile = file.path
        guard patches[file.path] == nil, let head = detailsHead else { return }
        Task {
            do {
                let patch = try await service.patch(for: ref, headSHA: head, path: file.path)
                if detailsHead == head { patches[file.path] = patch }
            } catch {
                Self.logger.error("Diff failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Ticks the file at once and puts the tick back if GitHub refuses it.
    func setViewed(_ file: PullRequestFile, _ viewed: Bool) {
        guard let head = detailsHead else { return }
        replace(file, viewed: viewed)
        Task {
            do {
                try await service.setViewed(viewed, for: ref, headSHA: head, path: file.path)
            } catch {
                Self.logger.error("Mark viewed failed: \(error.localizedDescription, privacy: .public)")
                if detailsHead == head { replace(file, viewed: !viewed) }
            }
        }
    }

    func comment(_ body: String) {
        Task {
            do {
                let comment = try await service.comment(on: ref, body: body)
                comments.append(comment)
            } catch {
                Self.logger.error("Comment failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func approve(_ sha: String) {
        mutate { [ref] in try await $0.approve(ref, expectedHead: sha) }
    }

    func merge(_ method: PullRequestMergeMethod, _ sha: String) {
        mutate { [ref] in try await $0.merge(ref, method: method, expectedHead: sha) }
    }

    func readyForReview() {
        mutate { [ref] in try await $0.readyForReview(ref) }
    }

    /// yagni: no disk cache. `PullRequest` is not Codable and no query revalidates through `GitHubCache`; pass a
    /// cache reader as `cachedPullRequest` once P5-18b measures first paint.
    private static func makeStore(_ ref: PullRequestRef, _ service: any PullRequestService) -> PullRequestStore {
        PullRequestStore(ref: ref) { try await service.pullRequest($0) }
    }

    private func revalidate(_ step: @escaping @Sendable (PullRequestStore) async throws -> Void) {
        let store = store
        Task {
            do {
                try await step(store)
                guard store === self.store, let state = await store.state else { return }
                phase = .loaded(state.pullRequest)
                hasNewCommits = state.movedHeadSHA != nil
                onLoad(state.pullRequest)
            } catch {
                Self.logger.error("Pull request load failed: \(error.localizedDescription, privacy: .public)")
                if pullRequest == nil { phase = .failed("Couldn’t load this pull request") }
            }
        }
    }

    /// A mutation that succeeded ran against the pinned head, so a fresh store loads past the 30 s refresh limit
    /// without losing a "Load new commits" banner.
    private func mutate(_ mutation: @escaping @Sendable (any PullRequestService) async throws -> Void) {
        Task { [service] in
            do {
                try await mutation(service)
                store = Self.makeStore(ref, service)
                load()
            } catch {
                Self.logger.error("Pull request action failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func replace(_ file: PullRequestFile, viewed: Bool) {
        guard let index = files.firstIndex(where: { $0.path == file.path }) else { return }
        files[index] = PullRequestFile(
            path: file.path, status: file.status, additions: file.additions, deletions: file.deletions, isViewed: viewed
        )
    }
}

/// The viewer in the PRs area: Summary with checks and the conversation, Code with the expanded file's diff, the
/// head banner and the actions footer.
struct PullRequestViewer: View {
    @ObservedObject var model: PullRequestViewModel
    let onOpenOnGitHub: () -> Void
    let onPopOut: (PullRequest) -> Void
    let onFix: (PullRequestCheck) -> Void

    var body: some View {
        PullRequestLoadView(phase: model.phase) { request in
            PRViewerView(request: request, onOpenOnGitHub: onOpenOnGitHub, onPopOut: { onPopOut(request) },
                         content: .init { section in
                switch section {
                case .summary:
                    VStack(alignment: .leading, spacing: 14) {
                        PRSummaryView(markdown: request.body)
                        PRChecksView(checks: request.checks, onFix: onFix)
                        PRConversationView(comments: model.comments, onSubmit: model.comment)
                    }
                case .code:
                    VStack(alignment: .leading, spacing: 12) {
                        PRCodeView(files: model.files, hasMore: model.nextPage != nil, selected: model.selectedFile,
                                   fileCount: request.changes.fileCount, onSelect: model.expand,
                                   onSetViewed: model.setViewed, onLoadMore: model.loadMore)
                        VStack(alignment: .leading, spacing: 0) {
                            PullRequestFileHeader(model: model, fileCount: request.changes.fileCount)
                            PullRequestFileDiff(model: model)
                        }
                    }
                    .task(id: model.files.first?.path) { model.expandFirstFile() }
                }
            } banner: {
                PRHeadBanner(hasNewCommits: model.hasNewCommits, onReload: model.loadNewCommits)
            } footer: {
                PRActionsView(request: request, onApprove: model.approve, onMerge: model.merge,
                              onReadyForReview: model.readyForReview)
            })
            .task(id: request.headSHA) { model.loadDetails() }
        }
    }
}

/// A pull request tab, as mock xsBUs draws it: the selected file's header across the top, the file list beside its
/// diff.
private struct PullRequestTabView: View {
    @ObservedObject var model: PullRequestViewModel
    @ObservedObject var theme: ThemeObserver

    var body: some View {
        PullRequestLoadView(phase: model.phase) { request in
            PRTabView {
                VStack(spacing: 0) {
                    PullRequestFileHeader(model: model, fileCount: request.changes.fileCount)
                    PRHeadBanner(hasNewCommits: model.hasNewCommits, onReload: model.loadNewCommits)
                }
            } files: {
                PRCodeView(files: model.files, hasMore: model.nextPage != nil, selected: model.selectedFile,
                           fileCount: request.changes.fileCount, onSelect: model.expand,
                           onSetViewed: model.setViewed, onLoadMore: model.loadMore)
            } diff: {
                PullRequestFileDiff(model: model)
            }
            .task(id: request.headSHA) { model.loadDetails() }
            .task(id: model.files.first?.path) { model.expandFirstFile() }
        }
        .environment(\.chromeTheme, theme.tokens.chrome)
    }
}

private struct PullRequestFileHeader: View {
    @ObservedObject var model: PullRequestViewModel
    /// Every file in the pull request, including pages not loaded yet.
    let fileCount: Int

    var body: some View {
        if let path = model.selectedFile, let index = model.files.firstIndex(where: { $0.path == path }) {
            PRFileDiffHeader(file: model.files[index], fileNumber: index + 1, fileCount: fileCount,
                             viewedCount: model.files.filter(\.isViewed).count)
        }
    }
}

/// The selected file's diff, once its patch has loaded.
private struct PullRequestFileDiff: View {
    @ObservedObject var model: PullRequestViewModel

    var body: some View {
        if let path = model.selectedFile, let file = model.files.first(where: { $0.path == path }),
           let patch = model.patches[path] {
            PRFileDiffView(file: file, patch: patch)
        }
    }
}

private struct PullRequestLoadView<Loaded: View>: View {
    let phase: PullRequestViewModel.Phase
    @ViewBuilder let loaded: (PullRequest) -> Loaded
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        switch phase {
        case .loading:
            chrome.surface.swiftUIColor
        case .failed(let message):
            Text(message)
                .textStyle(.tab)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(chrome.surface.swiftUIColor)
        case .loaded(let request):
            loaded(request)
        }
    }
}
