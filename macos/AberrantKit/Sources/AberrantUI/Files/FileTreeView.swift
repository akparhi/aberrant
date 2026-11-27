import AberrantCore
import SwiftUI

public struct FileTreeView: View {
    struct Entry: Identifiable, Sendable {
        let path: RepoPath
        let name: String
        let kind: FileTreeModel.Entry.Kind

        var id: RepoPath { path }
    }

    struct Source {
        let children: @Sendable (RepoPath?) async throws -> [Entry]
        let search: @Sendable (String) async throws -> [Entry]
        var stale: @Sendable () async -> AsyncStream<FileTreeModel.Stale> = { AsyncStream { $0.finish() } }
    }

    private enum Listing {
        case rows([Entry])
        case unavailable
    }

    private let source: Source
    private let status: GitStatus
    private let modeControls: AnyView?
    private let editorButton: AnyView?
    private let selected: RepoPath?
    private let onOpen: (RepoPath, Bool) -> Void
    @Environment(\.chromeTheme) private var chrome
    @State private var query: String
    @State private var listing: Listing?
    @State private var listedQuery: String
    @State private var expanded: Set<RepoPath>
    @State private var children: [RepoPath: Listing]

    /// `status` badges the rows, with paths relative to the project; it can change without the tree relisting.
    public init(
        model: FileTreeModel, project: ProjectID, status: GitStatus, modeControls: AnyView? = nil, editorButton: AnyView? = nil,
        selected: RepoPath? = nil, send: @escaping (WorkspaceCommand) -> Void
    ) {
        self.init(source: Source(
            children: { try await model.children(of: $0).map(Entry.init) },
            search: { try await model.search($0).map(Entry.init) },
            stale: { await model.staleListings() }
        ), status: status, modeControls: modeControls, editorButton: editorButton, selected: selected) { path, pin in
            send(.open(project, .file(path), pin: pin, origin: nil))
        }
    }

    public init(paths: [RepoPath]) {
        let rows = paths.map { Entry(path: $0, name: $0.rawValue, kind: .file) }
        self.init(source: Source(
            children: { _ in rows },
            search: { query in rows.filter { $0.name.localizedCaseInsensitiveContains(query) } }
        ), initial: .init(rows: rows)) { _, _ in }
    }

    struct InitialListing {
        let rows: [Entry]
        var query = ""
        var expandedChildren: [RepoPath: [Entry]] = [:]
    }

    init(
        source: Source, status: GitStatus = GitStatus(staged: [], unstaged: []), modeControls: AnyView? = nil,
        editorButton: AnyView? = nil, selected: RepoPath? = nil, initial: InitialListing? = nil, onOpen: @escaping (RepoPath, Bool) -> Void
    ) {
        self.source = source
        self.status = status
        self.modeControls = modeControls
        self.editorButton = editorButton
        self.selected = selected
        self.onOpen = onOpen
        let query = initial?.query ?? ""
        _query = State(initialValue: query)
        _listedQuery = State(initialValue: query)
        _listing = State(initialValue: initial.map { .rows($0.rows) })
        let expandedChildren = initial?.expandedChildren ?? [:]
        _expanded = State(initialValue: Set(expandedChildren.keys))
        _children = State(initialValue: expandedChildren.mapValues(Listing.rows))
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var body: some View {
        let term = searchTerm
        let badges = Badges(status)
        VStack(spacing: 0) {
            if let modeControls { modeControls.panelHeaderRow() }
            filterRow
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    switch term == listedQuery ? listing : nil {
                    case .rows(let entries) where entries.isEmpty:
                        message(term.isEmpty ? "No files" : "No matching files")
                    case .rows(let entries):
                        ForEach(visibleRows(entries, searching: !term.isEmpty)) { row in
                            fileRow(row, badges: badges, searching: !term.isEmpty)
                        }
                    case .unavailable:
                        message(term.isEmpty ? "Couldn’t load files" : "Couldn’t search files")
                    case nil:
                        message(term.isEmpty ? "Loading files…" : "Searching…")
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
        .task(id: term) {
            let result = await load {
                if term.isEmpty { return try await source.children(nil) }
                return try await source.search(term)
            }
            guard !Task.isCancelled, term == searchTerm, let result else { return }
            listing = result
            listedQuery = term
        }
        .task {
            for await stale in await source.stale() { await relist(stale) }
        }
    }

    /// Reads the stale listings again, keeping expansion. A loaded folder that can no longer be listed is gone, so it
    /// is forgotten rather than shown as an error.
    private func relist(_ stale: FileTreeModel.Stale) async {
        let term = searchTerm
        if term == listedQuery, !term.isEmpty || stale.includes(nil) {
            let result = await load {
                if term.isEmpty { return try await source.children(nil) }
                return try await source.search(term)
            }
            if let result, term == searchTerm { listing = result }
        }
        for directory in children.keys where stale.includes(directory) {
            guard let result = await load({ try await source.children(directory) }), children[directory] != nil else {
                continue
            }
            if case .rows = result {
                children[directory] = result
            } else {
                children[directory] = nil
                expanded.remove(directory)
            }
        }
    }

    /// The s0vi9 filter row under the panel header: a field filling the width, then collapse-all under the panel's caret.
    private var filterRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 13, height: 13)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                    .accessibilityHidden(true)
                TextField("Filter files", text: $query, prompt: Text(""))
                    .textFieldStyle(.plain)
                    .textStyle(.tab)
                    .onExitCommand { query = "" }
                    // A plain TextField draws its prompt in the system placeholder grey, not the mock's faint ink.
                    .background(alignment: .leading) {
                        if query.isEmpty {
                            Text("Filter files")
                                .textStyle(.tab)
                                .foregroundStyle(chrome.faintForeground.swiftUIColor)
                                .accessibilityHidden(true)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(chrome.background.swiftUIColor, in: .rect(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5).strokeBorder(chrome.border.swiftUIColor)
                    .allowsHitTesting(false)
            }
            editorButton
            Button {
                expanded.removeAll()
                children.removeAll()
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(chrome.faintForeground.swiftUIColor)
            .disabled(expanded.isEmpty)
            .accessibilityLabel("Collapse all folders")
            .help("Collapse all folders")
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
    }

    private struct VisibleRow: Identifiable {
        let entry: Entry
        let depth: Int
        var id: RepoPath { entry.id }
    }

    private func visibleRows(_ entries: [Entry], searching: Bool, depth: Int = 0) -> [VisibleRow] {
        entries.flatMap { entry in
            let row = VisibleRow(entry: entry, depth: depth)
            guard !searching, expanded.contains(entry.path), case .rows(let entries) = children[entry.path] else {
                return [row]
            }
            return [row] + visibleRows(entries, searching: false, depth: depth + 1)
        }
    }

    @ViewBuilder
    private func fileRow(_ row: VisibleRow, badges: Badges, searching: Bool) -> some View {
        let entry = row.entry
        let isExpanded = !searching && expanded.contains(entry.path)
        let label = FileTreeRow(entry: entry, staged: badges.staged[entry.path], unstaged: badges.unstaged[entry.path],
                                depth: row.depth, searching: searching, isExpanded: isExpanded,
                                isSelected: entry.path == selected)
        if entry.kind == .directory {
            if searching {
                label
            } else {
                Button {
                    if isExpanded {
                        expanded.remove(entry.path)
                        if case .unavailable = children[entry.path] { children.removeValue(forKey: entry.path) }
                    } else {
                        expanded.insert(entry.path)
                    }
                } label: { label }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .task(id: isExpanded) {
                    guard isExpanded, children[entry.path] == nil else { return }
                    let result = await load { try await source.children(entry.path) }
                    guard !Task.isCancelled, expanded.contains(entry.path), let result else { return }
                    children[entry.path] = result
                }
                if isExpanded, case .unavailable = children[entry.path] {
                    message("Couldn’t load folder").padding(.leading, CGFloat(row.depth + 1) * FileTreeRow.indent)
                }
            }
        } else {
            Button {
                onOpen(entry.path, false)
            } label: { label }
            .buttonStyle(.plain)
            .highPriorityGesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { result in
                switch result {
                case .first: onOpen(entry.path, true)
                case .second: onOpen(entry.path, false)
                }
            })
            .contextMenu {
                Button("Open and Pin") { onOpen(entry.path, true) }
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .textStyle(.tab)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(8)
    }

    private func load(_ fetch: () async throws -> [Entry]) async -> Listing? {
        do {
            return .rows(try await fetch())
        } catch is CancellationError {
            return nil
        } catch {
            return .unavailable
        }
    }
}

extension FileTreeView.Entry {
    init(_ entry: FileTreeModel.Entry) {
        self.init(path: entry.path, name: entry.name, kind: entry.kind)
    }
}

private struct Badges {
    let staged: [RepoPath: GitChange.Kind]
    let unstaged: [RepoPath: GitChange.Kind]

    init(_ status: GitStatus) {
        staged = Dictionary(status.staged.map { ($0.path, $0.kind) }, uniquingKeysWith: { _, latest in latest })
        unstaged = Dictionary(status.unstaged.map { ($0.path, $0.kind) }, uniquingKeysWith: { _, latest in latest })
    }
}
