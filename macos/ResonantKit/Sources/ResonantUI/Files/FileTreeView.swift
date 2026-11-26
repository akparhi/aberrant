import ResonantCore
import SwiftUI

public struct FileTreeView: View {
    struct Entry: Identifiable, Sendable {
        let path: RepoPath
        let name: String
        let kind: FileTreeModel.Entry.Kind
        var staged: GitChange.Kind?
        var unstaged: GitChange.Kind?

        var id: RepoPath { path }
    }

    struct Source {
        let children: @Sendable (RepoPath?) async throws -> [Entry]
        let search: @Sendable (String) async throws -> [Entry]
    }

    private enum Listing {
        case rows([Entry])
        case unavailable
    }

    private let source: Source
    private let modeControls: AnyView?
    private let onOpen: (RepoPath, Bool) -> Void
    @Environment(\.chromeTheme) private var chrome
    @State private var query: String
    @State private var listing: Listing?
    @State private var listedQuery: String
    @State private var expanded: Set<RepoPath>
    @State private var children: [RepoPath: Listing]

    public init(
        model: FileTreeModel, project: ProjectID, modeControls: AnyView? = nil,
        send: @escaping (WorkspaceCommand) -> Void
    ) {
        self.init(source: Source(
            children: { try await model.children(of: $0).map(Entry.init) },
            search: { try await model.search($0).map(Entry.init) }
        ), modeControls: modeControls) { path, pin in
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
        source: Source, modeControls: AnyView? = nil, initial: InitialListing? = nil,
        onOpen: @escaping (RepoPath, Bool) -> Void
    ) {
        self.source = source
        self.modeControls = modeControls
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
        VStack(spacing: 0) {
            controls
            Rectangle().fill(chrome.border.swiftUIColor).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    switch term == listedQuery ? listing : nil {
                    case .rows(let entries) where entries.isEmpty:
                        message(term.isEmpty ? "No files" : "No matching files")
                    case .rows(let entries):
                        ForEach(visibleRows(entries, searching: !term.isEmpty)) { row in
                            fileRow(row, searching: !term.isEmpty)
                        }
                    case .unavailable:
                        message(term.isEmpty ? "Couldn’t load files" : "Couldn’t search files")
                    case nil:
                        message(term.isEmpty ? "Loading files…" : "Searching…")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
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
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if let modeControls {
                modeControls
            } else {
                Text("Files").font(.caption.weight(.semibold))
            }
            Spacer(minLength: 2)
            TextField("Search files", text: $query, prompt: Text("Search files"))
                .textFieldStyle(.plain)
                .font(.caption)
                .padding(.horizontal, 6)
                .frame(minWidth: 60, maxWidth: 150, minHeight: 24)
                .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 4))
                .onExitCommand { query = "" }
            Button {
                expanded.removeAll()
                children.removeAll()
            } label: {
                Image(systemName: "minus.square.fill")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .disabled(expanded.isEmpty)
            .accessibilityLabel("Collapse all folders")
            .help("Collapse all folders")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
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
    private func fileRow(_ row: VisibleRow, searching: Bool) -> some View {
        let entry = row.entry
        let isExpanded = !searching && expanded.contains(entry.path)
        let label = FileTreeRow(entry: entry, depth: row.depth, searching: searching, isExpanded: isExpanded)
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
                    message("Couldn’t load folder").padding(.leading, CGFloat(row.depth + 1) * 14)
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
            .font(.caption)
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
        self.init(path: entry.path, name: entry.name, kind: entry.kind, staged: entry.staged, unstaged: entry.unstaged)
    }
}
