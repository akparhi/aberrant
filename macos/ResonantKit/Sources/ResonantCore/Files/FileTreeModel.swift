import Foundation

public actor FileTreeModel {
    public struct Entry: Equatable, Identifiable, Sendable {
        public enum Kind: Equatable, Sendable {
            case file, directory, symbolicLink
        }

        public let path: RepoPath
        public let name: String
        public let kind: Kind

        public var id: RepoPath { path }
    }

    public enum Failure: Error, Equatable, Sendable {
        case invalidDirectory(RepoPath)
    }

    /// The listings a disk change may have altered, to be read again if loaded.
    public enum Stale: Equatable, Sendable {
        case all
        /// nil is the project root.
        case directories(Set<RepoPath?>)

        public func includes(_ directory: RepoPath?) -> Bool {
            switch self {
            case .all: true
            case .directories(let directories): directories.contains(directory)
            }
        }
    }

    private let root: URL
    /// FSEvents reports real paths, which can differ from `root` (`/private/var` for `/var`).
    private let realRoot: String
    private var listeners: [UUID: AsyncStream<Stale>.Continuation] = [:]

    public init(root: URL) {
        self.root = root
        realRoot = FileWatcher.realPath(root) ?? root.standardizedFileURL.path
    }

    /// Emits the listings each later disk change makes stale, until the consuming task is cancelled.
    public func staleListings() -> AsyncStream<Stale> {
        let (stream, continuation) = AsyncStream<Stale>.makeStream()
        let id = UUID()
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeListener(id) }
        }
        return stream
    }

    /// Tells listeners which listings `change` made stale: each changed path's parent, and the path itself in case it
    /// was a loaded directory that is gone now. Changes outside the project or under `.git` stale nothing.
    public func diskChanged(_ change: FileWatcher.Change) {
        let stale: Stale
        switch change {
        case .unknown:
            stale = .all
        case .paths(let paths):
            var directories: Set<RepoPath?> = []
            for path in paths where path.hasPrefix(realRoot + "/") {
                let components = path.dropFirst(realRoot.count + 1).split(separator: "/")
                guard !components.isEmpty, !components.contains(".git") else { continue }
                directories.insert(RepoPath(rawValue: components.joined(separator: "/")))
                directories.insert(components.count == 1
                    ? nil : RepoPath(rawValue: components.dropLast().joined(separator: "/")))
            }
            guard !directories.isEmpty else { return }
            stale = .directories(directories)
        }
        for listener in listeners.values { listener.yield(stale) }
    }

    private func removeListener(_ id: UUID) {
        listeners[id] = nil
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
        return Entry(path: path, name: name, kind: try kind(at: url))
    }

    private func kind(at url: URL) throws -> Entry.Kind {
        let values = try url.resourceValues(forKeys: Self.entryKeys)
        if values.isSymbolicLink == true { return .symbolicLink }
        return values.isDirectory == true ? .directory : .file
    }
}
