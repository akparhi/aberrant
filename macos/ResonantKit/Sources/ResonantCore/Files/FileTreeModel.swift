import Foundation

public actor FileTreeModel {
    public struct Entry: Equatable, Identifiable, Sendable {
        public enum Kind: Equatable, Sendable {
            case file, directory, symbolicLink
        }

        public let path: RepoPath
        public let name: String
        public let kind: Kind
        public let staged: GitChange.Kind?
        public let unstaged: GitChange.Kind?

        public var id: RepoPath { path }
    }

    public enum Failure: Error, Equatable, Sendable {
        case invalidDirectory(RepoPath)
    }

    private let root: URL
    private var staged: [RepoPath: GitChange.Kind] = [:]
    private var unstaged: [RepoPath: GitChange.Kind] = [:]

    public init(root: URL) {
        self.root = root
    }

    /// Replaces the previous overlay. The caller refreshes Git status independently of the tree.
    public func updateStatus(_ status: GitStatus) {
        staged = Dictionary(status.staged.map { ($0.path, $0.kind) }, uniquingKeysWith: { _, latest in latest })
        unstaged = Dictionary(status.unstaged.map { ($0.path, $0.kind) }, uniquingKeysWith: { _, latest in latest })
    }

    /// Lists immediate children. Pass nil to list the project root.
    public func children(of directory: RepoPath? = nil) throws -> [Entry] {
        let parent = try directory.map(directoryURL) ?? root
        return try contents(of: parent).map { url in
            try entry(at: url, under: directory)
        }.sorted { lhs, rhs in
            let lhsDirectory = lhs.kind == .directory
            let rhsDirectory = rhs.kind == .directory
            return lhsDirectory == rhsDirectory ? lhs.name < rhs.name : lhsDirectory
        }
    }

    /// Returns a flat list of basename matches, ordered by project-relative path.
    /// A blank query lists the root, as clearing search returns to browsing.
    public func search(_ query: String) throws -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return try children() }

        var matches: [Entry] = []
        var pending: [(URL, RepoPath?)] = [(root, nil)]
        while let (parent, path) = pending.popLast() {
            try Task.checkCancellation()
            for url in try contents(of: parent) {
                try Task.checkCancellation()
                let entry = try entry(at: url, under: path)
                if entry.kind == .directory {
                    pending.append((url, entry.path))
                }
                if entry.name.localizedCaseInsensitiveContains(query) {
                    matches.append(entry)
                }
            }
        }
        return matches.sorted { $0.path.rawValue < $1.path.rawValue }
    }

    private func directoryURL(_ path: RepoPath) throws -> URL {
        var url = root
        for component in path.rawValue.split(separator: "/", omittingEmptySubsequences: false) {
            guard !component.isEmpty, component != ".", component != "..", component != ".git",
                !component.contains("\0") else {
                throw Failure.invalidDirectory(path)
            }
            url.appendPathComponent(String(component))
            guard try kind(at: url) == .directory else { throw Failure.invalidDirectory(path) }
        }
        return url
    }

    private static let entryKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]

    private func contents(of directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(Self.entryKeys))
            .filter { $0.lastPathComponent != ".git" }
    }

    private func entry(at url: URL, under parent: RepoPath?) throws -> Entry {
        let name = url.lastPathComponent
        let path = RepoPath(rawValue: parent.map { "\($0.rawValue)/\(name)" } ?? name)
        return Entry(path: path, name: name, kind: try kind(at: url), staged: staged[path], unstaged: unstaged[path])
    }

    private func kind(at url: URL) throws -> Entry.Kind {
        let values = try url.resourceValues(forKeys: Self.entryKeys)
        if values.isSymbolicLink == true { return .symbolicLink }
        return values.isDirectory == true ? .directory : .file
    }
}
