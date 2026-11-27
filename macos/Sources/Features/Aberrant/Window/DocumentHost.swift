import AppKit
import os
import AberrantCore
import AberrantEditor
import AberrantUI
import SwiftUI

/// Shows file and diff tabs in the content slot. File editors stay live by `DocumentPolicy` (D18): every tab with
/// unsaved edits, plus the three most recently selected clean ones. A released tab reloads from disk when selected
/// and gets its scroll and selection back. Diff tabs reload from git on every select.
/// A file or diff tab that has nothing left to show when it loads is closed, which drops stale restored tabs.
@MainActor
final class DocumentHost: ContentSlot {
    private enum Body {
        case file(FileDocument)
        case diff(DiffDocument)
    }

    private struct Mounted {
        let tab: TabID
        let view: NSView
        let body: Body
    }

    private static let focusRetryLimit = 50

    private let documents: any DocumentService
    private let git: any GitService
    private let policy = DocumentPolicy<FileEditor>()
    private let placeholder = EmptyContentSlot()
    private let alive = NSHashTable<FileDocument>.weakObjects()
    private var store: WorkspaceStore?
    private var theme: ThemeObserver?
    private var mounted: Mounted?
    /// Shows pull request tabs; until it is set they get the placeholder.
    var pullRequests: (any ContentSlot)?

    nonisolated init(documents: any DocumentService = DocumentStore(), git: any GitService = GitClient()) {
        self.documents = documents
        self.git = git
    }

    /// Call before the first `show`; until then every tab gets the placeholder.
    func connect(store: WorkspaceStore, theme: ThemeObserver) {
        self.store = store
        self.theme = theme
    }

    func show(_ tab: TabID, in container: NSView) {
        if let mounted { hide(mounted.tab) }
        guard let store, let theme, let entry = store.tab(tab),
              let root = store.state.projects.first(where: { $0.id == entry.project })?.cwd else {
            return placeholder.show(tab, in: container)
        }
        let view: NSView
        let body: Body
        switch entry.content {
        case .file(let path):
            let editor = fileEditor(tab, url: root.appendingPathComponent(path.rawValue), theme: theme)
            (view, body) = (editor.view, .file(editor.document))
        case .diff(let path, let staged):
            let document = DiffDocument(path: path, staged: staged, root: root, git: git) { [weak self] in
                self?.store?.send(.closeTab(tab, discardEdits: false))
            }
            (view, body) = (NSHostingView(rootView: DiffDocumentView(document: document, theme: theme)), .diff(document))
        case .pullRequest:
            return (pullRequests ?? placeholder).show(tab, in: container)
        case .terminal:
            return placeholder.show(tab, in: container)
        }
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view, positioned: .above, relativeTo: nil)
        mounted = Mounted(tab: tab, view: view, body: body)
        focus(view)
    }

    func hide(_ tab: TabID) {
        placeholder.hide(tab)
        pullRequests?.hide(tab)
        guard let mounted, mounted.tab == tab else { return }
        if let window = mounted.view.window, let responder = window.firstResponder as? NSView,
           responder.isDescendant(of: mounted.view) {
            window.makeFirstResponder(nil)
        }
        mounted.view.removeFromSuperview()
        if case .diff(let document) = mounted.body { document.cancel() }
        self.mounted = nil
    }

    /// The shown file and its cursor line, for opening it in an external editor.
    var activeFile: (url: URL, line: Int)? {
        guard case .file(let document) = mounted?.body else { return nil }
        return (document.url, document.cursorLine)
    }

    /// Forgets a closed tab's editor and its stashed view state.
    func close(_ tab: TabID) {
        policy.close(tab)
    }

    private func fileEditor(_ tab: TabID, url: URL, theme: ThemeObserver) -> FileEditor {
        func make(_ state: DocumentViewState) -> FileEditor {
            let document = FileDocument(url: url, viewState: EditorViewState(state), service: documents) { [weak self] in
                self?.handle($0, from: tab)
            }
            alive.add(document)
            let view = FileHostingView(rootView: FileDocumentView(document: document, theme: theme))
            return FileEditor(document: document, view: view)
        }
        let editor = policy.activate(tab, makeEditor: make)
        // A project that moved since the editor loaded reloads from its new place; a draft stays with its old file.
        guard editor.document.url != url, !editor.document.isDirty else { return editor }
        policy.close(tab)
        return policy.activate(tab, makeEditor: make)
    }

    private func handle(_ event: FileDocument.Event, from tab: TabID) {
        switch event {
        case .dirtyChanged(let isDirty):
            policy.setDirty(isDirty, for: tab)
            store?.send(.setUnsavedEdits(tab, isDirty))
        case .viewStateChanged(let state):
            policy.updateViewState(DocumentViewState(state), for: tab)
        case .loaded:
            focusEditor(of: tab)
        case .missing:
            store?.send(.closeTab(tab, discardEdits: false))
        case .discarded:
            store?.send(.closeTab(tab, discardEdits: true))
        }
    }

    /// Brings the live editors under `root` and the shown diff in line with the disk after its files changed.
    func filesChanged(under root: URL) {
        let prefix = root.standardizedFileURL.path + "/"
        for document in alive.allObjects where document.url.standardizedFileURL.path.hasPrefix(prefix) {
            document.reloadFromDisk()
        }
        if case .diff(let document) = mounted?.body, document.root.standardizedFileURL == root.standardizedFileURL {
            document.load()
        }
    }

    private func focus(_ view: NSView) {
        view.window?.makeFirstResponder(view.firstDescendant(NSTextView.self) ?? view)
    }

    /// SwiftUI builds the text view on a later update than the one that loads the document, so this looks again
    /// on each of the next main-queue turns while the tab stays shown.
    private func focusEditor(of tab: TabID, attempt: Int = 0) {
        guard let mounted, mounted.tab == tab else { return }
        if let editor = mounted.view.firstDescendant(NSTextView.self) {
            mounted.view.window?.makeFirstResponder(editor)
        } else if attempt < Self.focusRetryLimit {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
                self?.focusEditor(of: tab, attempt: attempt + 1)
            }
        }
    }
}

private extension EditorViewState {
    init(_ state: DocumentViewState) {
        self.init(selection: state.selection, scrollOffset: CGPoint(x: state.scrollX, y: state.scrollY))
    }
}

private extension DocumentViewState {
    init(_ state: EditorViewState) {
        self.init(selection: state.selection, scrollX: state.scrollOffset.x, scrollY: state.scrollOffset.y)
    }
}

private extension NSView {
    func firstDescendant<View: NSView>(_ type: View.Type) -> View? {
        for child in subviews {
            if let match = child as? View ?? child.firstDescendant(type) { return match }
        }
        return nil
    }
}

// MARK: File tabs

/// What the policy keeps live for a file tab. The view holds the document, so releasing this releases both.
private final class FileEditor {
    let document: FileDocument
    let view: NSView

    init(document: FileDocument, view: NSView) {
        self.document = document
        self.view = view
    }
}

/// One file's buffer for as long as its editor is live. Only a change of phase, dirty state or conflict redraws the
/// tab; keystrokes and scrolling reach the editor directly.
@MainActor
private final class FileDocument: ObservableObject {
    enum Event {
        case dirtyChanged(Bool)
        case viewStateChanged(EditorViewState)
        case loaded
        case missing
        case discarded
    }

    enum Phase {
        case loading
        case loaded(DocumentSnapshot, highlightedExtension: String?)
        case failed(String)
    }

    /// Files over 1 MB open without highlighting (PLAN.md, P3 budget).
    private static let highlightLimit = 1_000_000
    private static let logger = Logger(subsystem: "aberrant", category: "documents")

    let url: URL
    @Published private(set) var phase = Phase.loading
    @Published private(set) var isDirty = false
    @Published private(set) var conflict: DocumentStore.Buffer.Conflict?
    private var buffer: DocumentStore.Buffer?
    /// A draft the user kept after its file was deleted; the next save writes the file again.
    private var isOrphaned = false
    /// A reload while a save is on its way would see the save's own write as someone else's, so it waits for the save.
    private var isSaving = false
    private var reloadAfterSave = false
    private let service: any DocumentService
    private let onEvent: (Event) -> Void

    var text: String {
        get { buffer?.text ?? "" }
        set {
            guard buffer != nil else { return }
            buffer?.text = newValue
            publish()
        }
    }

    var viewState: EditorViewState {
        didSet { onEvent(.viewStateChanged(viewState)) }
    }

    /// The 1-based line holding the cursor.
    var cursorLine: Int {
        let prefix = (text as NSString).substring(to: min(viewState.selection.location, (text as NSString).length))
        return prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    init(url: URL, viewState: EditorViewState, service: any DocumentService, onEvent: @escaping (Event) -> Void) {
        self.url = url
        self.viewState = viewState
        self.service = service
        self.onEvent = onEvent
        Task { [weak self] in
            do {
                let snapshot = try await service.load(url)
                self?.didLoad(snapshot)
            } catch DocumentError.notFound {
                self?.onEvent(.missing)
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    var isLoaded: Bool {
        if case .loaded = phase { true } else { false }
    }

    /// Writes the draft unless the file changed on disk since it loaded, which shows the conflict bar instead.
    func save() {
        guard !isSaving, conflict == nil, let buffer, buffer.isDirty || isOrphaned else { return }
        isSaving = true
        let text = buffer.text
        let recreate = isOrphaned
        Task {
            defer {
                isSaving = false
                if reloadAfterSave { reloadFromDisk() }
            }
            do {
                let saved = if recreate {
                    try await write(text)
                } else {
                    try await service.save(text, to: url, expectedVersion: buffer.base.version)
                }
                isOrphaned = false
                rebase(on: saved, keepingDraft: self.buffer?.text)
            } catch DocumentError.conflict(let current) {
                receive(current)
            } catch {
                Self.logger.error("Could not save \(self.url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Takes the file as it is on disk now: a clean buffer reloads, an unsaved one shows the conflict bar.
    func reloadFromDisk() {
        guard buffer != nil else { return }
        reloadAfterSave = isSaving
        guard !isSaving else { return }
        Task {
            let current: DocumentSnapshot?
            do {
                current = try await service.load(url)
            } catch DocumentError.notFound {
                current = nil
            } catch {
                return
            }
            guard !isSaving else {
                reloadAfterSave = true
                return
            }
            receive(current)
        }
    }

    func keepDraft() {
        switch conflict {
        case .modified(let disk):
            rebase(on: disk, keepingDraft: buffer?.text)
        case .deleted:
            isOrphaned = true
            publish()
        case nil:
            break
        }
    }

    func useDiskVersion() {
        guard case .modified(let disk) = conflict else { return }
        rebase(on: disk, keepingDraft: nil)
    }

    func discardDraft() {
        onEvent(.discarded)
    }

    private func didLoad(_ snapshot: DocumentSnapshot) {
        buffer = DocumentStore.Buffer(snapshot)
        show(snapshot)
        onEvent(.loaded)
    }

    private func receive(_ current: DocumentSnapshot?) {
        guard var next = buffer else { return }
        guard current != nil || next.isDirty || isOrphaned else { return onEvent(.missing) }
        if current != nil { isOrphaned = false }
        let base = next.base
        next.receiveDiskChange(current)
        buffer = next
        if next.base != base { show(next.base) }
        publish()
    }

    /// A nil draft takes the disk text into the editor; a draft stays in it, now based on the disk version.
    private func rebase(on snapshot: DocumentSnapshot, keepingDraft draft: String?) {
        var next = DocumentStore.Buffer(snapshot)
        if let draft { next.text = draft } else { show(snapshot) }
        buffer = next
        publish()
    }

    /// The editor takes its text from the binding when the phase changes.
    private func show(_ snapshot: DocumentSnapshot) {
        let highlighted = snapshot.text.utf8.count <= Self.highlightLimit ? snapshot.url.pathExtension : nil
        phase = .loaded(snapshot, highlightedExtension: highlighted)
    }

    private func publish() {
        let conflict = isOrphaned ? nil : buffer?.conflict
        if conflict != self.conflict { self.conflict = conflict }
        let isDirty = isOrphaned || (buffer?.isDirty ?? false)
        guard isDirty != self.isDirty else { return }
        self.isDirty = isDirty
        onEvent(.dirtyChanged(isDirty))
    }

    /// `DocumentService` saves only over an existing file, so a kept draft of a deleted one is written here. A file
    /// someone recreated in the meantime is a conflict, not something to overwrite.
    private func write(_ text: String) async throws -> DocumentSnapshot {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            throw DocumentError.conflict(current: try? await service.load(url))
        }
        return try await service.load(url)
    }
}

/// Sends ⌘S to the shown file's document. The editor is the content slot's only view while it shows, so the key
/// saves it wherever focus sits in the window.
private final class FileHostingView: NSHostingView<FileDocumentView> {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers == "s" else { return super.performKeyEquivalent(with: event) }
        rootView.document.save()
        return true
    }
}

private struct FileDocumentView: View {
    @ObservedObject var document: FileDocument
    @ObservedObject var theme: ThemeObserver

    var body: some View {
        Group {
            switch document.phase {
            case .loading:
                theme.tokens.chrome.background.swiftUIColor
            case .failed(let message):
                DocumentMessage(text: message, chrome: theme.tokens.chrome)
            case .loaded(let snapshot, let highlightedExtension):
                FileTabView(
                    document: snapshot, status: status,
                    openInEditor: AnyView(OpenInEditorButton(file: document.url) { document.cursorLine }),
                    editor: {
                        EditorView(text: $document.text, theme: theme.tokens.syntax, viewState: $document.viewState,
                                   fileExtension: highlightedExtension)
                    }
                )
            }
        }
        .environment(\.chromeTheme, theme.tokens.chrome)
    }

    private var status: FileTabView<EditorView>.Status {
        switch document.conflict {
        case .modified: .conflict(keepDraft: document.keepDraft, useDiskVersion: document.useDiskVersion)
        case .deleted: .deletedOnDisk(keepDraft: document.keepDraft, discardDraft: document.discardDraft)
        case nil: document.isDirty ? .unsaved : .clean
        }
    }
}

// MARK: Diff tabs

@MainActor
private final class DiffDocument: ObservableObject {
    enum Phase {
        case loading
        case loaded(GitDiff, staged: Bool, headCommit: String?)
        case failed(String)
    }

    @Published private(set) var phase = Phase.loading
    let root: URL
    private let path: RepoPath
    private let staged: Bool
    private let git: any GitService
    private let onEmpty: () -> Void
    private var loading: Task<Void, Never>?

    var isLoaded: Bool {
        if case .loaded = phase { true } else { false }
    }

    /// `onEmpty` runs when the worktree or the diff is gone, unless the tab was hidden before the load finished.
    init(path: RepoPath, staged: Bool, root: URL, git: any GitService, onEmpty: @escaping () -> Void) {
        self.path = path
        self.staged = staged
        self.root = root
        self.git = git
        self.onEmpty = onEmpty
        load()
    }

    /// Reads the diff from git again; the last one stays on screen until the new one arrives.
    func load() {
        loading?.cancel()
        loading = Task { [weak self, path, staged, root, git, onEmpty] in
            do {
                let worktree = try await git.worktree(containing: root)
                var diff: GitDiff?
                if let worktree {
                    diff = try await git.diff(for: path, in: worktree, staged: staged)
                }
                guard !Task.isCancelled else { return }
                guard let diff else {
                    if self != nil { onEmpty() }
                    return
                }
                self?.phase = .loaded(diff, staged: staged, headCommit: worktree?.headCommit)
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        loading?.cancel()
    }
}

private struct DiffDocumentView: View {
    @ObservedObject var document: DiffDocument
    @ObservedObject var theme: ThemeObserver

    var body: some View {
        Group {
            switch document.phase {
            case .loading:
                theme.tokens.chrome.background.swiftUIColor
            case .failed(let message):
                DocumentMessage(text: message, chrome: theme.tokens.chrome)
            case .loaded(let diff, let staged, let headCommit):
                DiffTabView(diff: diff, staged: staged, headCommit: headCommit)
            }
        }
        .environment(\.chromeTheme, theme.tokens.chrome)
    }
}

private struct DocumentMessage: View {
    let text: String
    let chrome: ChromeTheme

    var body: some View {
        Text(text)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(chrome.background.swiftUIColor)
    }
}

// MARK: Debug

extension DocumentHost {
    /// Harness-only actions. `documents` reports the live editors, with the shown text only for target `text`
    /// because the control ledger keeps each keyed result for minutes; `document-open` opens `file:<path>`,
    /// `diff:<path>` or `staged:<path>` pinned in the selected project; `document-type` types into the shown editor;
    /// `document-save` hands the window ⌘S as the key path does.
    func debugPerform(action: String, target: String) -> JSONRPC.Value? {
        switch action {
        case "documents":
            return .object([
                "live": .array(policy.liveTabIDs.map(\.rawValue.uuidString).sorted().map(JSONRPC.Value.string)),
                "alive": .integer(Int64(alive.allObjects.count)),
                "mounted": mounted.map { debugValue($0, text: target == "text") } ?? .null,
            ])
        case "document-open":
            guard let store, let project = store.state.selectedProject,
                  let separator = target.firstIndex(of: ":") else { return .null }
            let path = RepoPath(rawValue: String(target[target.index(after: separator)...]))
            let content: AberrantCore.TabContent
            switch target[..<separator] {
            case "file": content = .file(path)
            case "diff": content = .diff(path, staged: false)
            case "staged": content = .diff(path, staged: true)
            default: return .null
            }
            store.send(.open(project, content, pin: true, origin: nil))
            return .null
        case "document-type":
            guard let mounted, mounted.tab.rawValue.uuidString == target.uppercased(),
                  let editor = mounted.view.firstDescendant(NSTextView.self) else { return .bool(false) }
            editor.insertText("// edited\n", replacementRange: editor.selectedRange())
            return .bool(true)
        case "document-save":
            guard let window = mounted?.view.window, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "s", charactersIgnoringModifiers: "s",
                isARepeat: false, keyCode: 1
            ) else { return .bool(false) }
            return .bool(window.performKeyEquivalent(with: event))
        default:
            return nil
        }
    }

    private func debugValue(_ mounted: Mounted, text: Bool) -> JSONRPC.Value {
        let (kind, loaded, conflict): (String, Bool, String?) = switch mounted.body {
        case .file(let document): ("file", document.isLoaded, document.conflict.map {
            if case .deleted = $0 { "deleted" } else { "modified" }
        })
        case .diff(let document): ("diff", document.isLoaded, nil)
        }
        let responder = mounted.view.window?.firstResponder as? NSView
        return .object([
            "tab": .string(mounted.tab.rawValue.uuidString),
            "kind": .string(kind),
            "loaded": .bool(loaded),
            "text": text ? .string(mounted.view.firstDescendant(NSTextView.self)?.string ?? "") : .null,
            // A file tab counts as focused only once its text view holds focus.
            "focused": .bool((responder?.isDescendant(of: mounted.view) ?? false) && (kind != "file" || responder is NSTextView)),
            "conflict": conflict.map(JSONRPC.Value.string) ?? .null,
        ])
    }
}
