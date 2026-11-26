import AppKit
import ResonantCore
import ResonantEditor
import ResonantUI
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
        case .terminal, .pullRequest:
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
        guard let mounted, mounted.tab == tab else { return }
        if let window = mounted.view.window, let responder = window.firstResponder as? NSView,
           responder.isDescendant(of: mounted.view) {
            window.makeFirstResponder(nil)
        }
        mounted.view.removeFromSuperview()
        self.mounted = nil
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
            return FileEditor(document: document, view: NSHostingView(rootView: FileDocumentView(document: document, theme: theme)))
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

/// One file's buffer for as long as its editor is live. Only a change of phase or dirty state redraws the tab;
/// keystrokes and scrolling reach the editor directly.
@MainActor
private final class FileDocument: ObservableObject {
    enum Event {
        case dirtyChanged(Bool)
        case viewStateChanged(EditorViewState)
        case loaded
        case missing
    }

    enum Phase {
        case loading
        case loaded(DocumentSnapshot, highlightedExtension: String?)
        case failed(String)
    }

    /// Files over 1 MB open without highlighting (PLAN.md, P3 budget).
    private static let highlightLimit = 1_000_000

    let url: URL
    @Published private(set) var phase = Phase.loading
    @Published private(set) var isDirty = false
    private var buffer: DocumentStore.Buffer?
    private let onEvent: (Event) -> Void

    var text: String {
        get { buffer?.text ?? "" }
        set {
            guard buffer != nil else { return }
            buffer?.text = newValue
            let isDirty = buffer?.isDirty ?? false
            guard isDirty != self.isDirty else { return }
            self.isDirty = isDirty
            onEvent(.dirtyChanged(isDirty))
        }
    }

    var viewState: EditorViewState {
        didSet { onEvent(.viewStateChanged(viewState)) }
    }

    init(url: URL, viewState: EditorViewState, service: any DocumentService, onEvent: @escaping (Event) -> Void) {
        self.url = url
        self.viewState = viewState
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

    private func didLoad(_ snapshot: DocumentSnapshot) {
        buffer = DocumentStore.Buffer(snapshot)
        let highlighted = snapshot.text.utf8.count <= Self.highlightLimit ? snapshot.url.pathExtension : nil
        phase = .loaded(snapshot, highlightedExtension: highlighted)
        onEvent(.loaded)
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
                    document: snapshot, status: document.isDirty ? .unsaved : .clean,
                    onOpenExternally: { NSWorkspace.shared.open($0) },
                    editor: {
                        EditorView(text: $document.text, theme: theme.tokens.syntax, viewState: $document.viewState,
                                   fileExtension: highlightedExtension)
                    }
                )
            }
        }
        .environment(\.chromeTheme, theme.tokens.chrome)
    }
}

// MARK: Diff tabs

@MainActor
private final class DiffDocument: ObservableObject {
    enum Phase {
        case loading
        case loaded(GitDiff, staged: Bool)
        case failed(String)
    }

    @Published private(set) var phase = Phase.loading

    var isLoaded: Bool {
        if case .loaded = phase { true } else { false }
    }

    /// `onEmpty` runs when the worktree or the diff is gone, unless the tab was hidden before the load finished.
    init(path: RepoPath, staged: Bool, root: URL, git: any GitService, onEmpty: @escaping () -> Void) {
        Task { [weak self] in
            do {
                guard let worktree = try await git.worktree(containing: root),
                      let diff = try await git.diff(for: path, in: worktree, staged: staged) else {
                    if self != nil { onEmpty() }
                    return
                }
                self?.phase = .loaded(diff, staged: staged)
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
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
            case .loaded(let diff, let staged):
                DiffTabView(diff: diff, staged: staged)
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
    /// Harness-only actions. `documents` reports the live editors; `document-open` opens `file:<path>`,
    /// `diff:<path>` or `staged:<path>` pinned in the selected project; `document-type` types into the shown editor.
    func debugPerform(action: String, target: String) -> JSONRPC.Value? {
        switch action {
        case "documents":
            return .object([
                "live": .array(policy.liveTabIDs.map(\.rawValue.uuidString).sorted().map(JSONRPC.Value.string)),
                "alive": .integer(Int64(alive.allObjects.count)),
                "mounted": mounted.map(debugValue) ?? .null,
            ])
        case "document-open":
            guard let store, let project = store.state.selectedProject,
                  let separator = target.firstIndex(of: ":") else { return .null }
            let path = RepoPath(rawValue: String(target[target.index(after: separator)...]))
            let content: ResonantCore.TabContent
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
        default:
            return nil
        }
    }

    private func debugValue(_ mounted: Mounted) -> JSONRPC.Value {
        let (kind, loaded) = switch mounted.body {
        case .file(let document): ("file", document.isLoaded)
        case .diff(let document): ("diff", document.isLoaded)
        }
        let responder = mounted.view.window?.firstResponder as? NSView
        return .object([
            "tab": .string(mounted.tab.rawValue.uuidString),
            "kind": .string(kind),
            "loaded": .bool(loaded),
            "text": .string(mounted.view.firstDescendant(NSTextView.self)?.string ?? ""),
            // A file tab counts as focused only once its text view holds focus.
            "focused": .bool((responder?.isDescendant(of: mounted.view) ?? false) && (kind != "file" || responder is NSTextView)),
        ])
    }
}
