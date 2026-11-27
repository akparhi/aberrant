import Foundation
import AberrantCore
import Testing

struct FileTreeModelTests {
    @Test func listsOneLevelAndFindsNamesAcrossFiftyThousandFiles() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in 0..<50 {
            let directory = root.appendingPathComponent("folder-\(folder)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            for file in 0..<1_000 {
                let name = folder == 49 && file == 999 ? "Needle.swift" : "file-\(file).txt"
                try Data().write(to: directory.appendingPathComponent(name))
            }
        }
        let model = FileTreeModel(root: root)
        let topLevel = try await model.children()
        #expect(topLevel.count == 50)
        #expect(topLevel.allSatisfy { $0.kind == .directory && $0.name == $0.path.rawValue })
        let expanded = try await model.children(of: RepoPath(rawValue: "folder-49"))
        #expect(expanded.count == 1_000)
        #expect(expanded.allSatisfy { $0.path.rawValue == "folder-49/\($0.name)" })
        let matches = try await model.search("needle.SWIFT")
        #expect(matches.map(\.path.rawValue) == ["folder-49/Needle.swift"])
        let folderMatches = try await model.search("folder-49")
        #expect(folderMatches.map(\.path.rawValue) == ["folder-49"])
        #expect(try await model.search("  ") == topLevel)
    }

    @Test func leavesSymlinksUnexpandedAndOmitsGitMetadata() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let git = root.appendingPathComponent(".git")
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: false)
        try Data().write(to: git.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: root)
        try Data().write(to: root.appendingPathComponent(".gitignore"))

        let model = FileTreeModel(root: root)
        let entries = try await model.children()
        #expect(Set(entries.map(\.name)) == ["alias", ".gitignore"])
        #expect(entries.first { $0.name == "alias" }?.kind == .symbolicLink)
        #expect(try await model.search("secret").isEmpty)
        for path in ["alias", "../", "/tmp", ".git"] {
            let directory = RepoPath(rawValue: path)
            await #expect(throws: FileTreeModel.Failure.invalidDirectory(directory)) {
                try await model.children(of: directory)
            }
        }
    }

    @Test(.timeLimit(.minutes(1))) func stalesTheParentsOfACreatedFolderAndFile() async throws {
        try await withWatchedTree { root, tree in
            try FileManager.default.createDirectory(at: root.appendingPathComponent("src"),
                                                    withIntermediateDirectories: false)
            try Data().write(to: root.appendingPathComponent("src/new.swift"))

            try await tree.awaitStale(nil, "src")
            #expect(try await tree.model.children().map(\.name) == ["src"])
            #expect(try await tree.model.children(of: RepoPath(rawValue: "src")).map(\.name) == ["new.swift"])
        }
    }

    @Test(.timeLimit(.minutes(1))) func stalesADeletedFolderAndTheParentOfADeletedFile() async throws {
        try await withWatchedTree(files: ["src/old.swift", "src/kept.swift", "gone/inner.txt"]) { root, tree in
            try FileManager.default.removeItem(at: root.appendingPathComponent("src/old.swift"))
            try FileManager.default.removeItem(at: root.appendingPathComponent("gone"))

            try await tree.awaitStale(nil, "src", "gone")
            #expect(try await tree.model.children().map(\.name) == ["src"])
            #expect(try await tree.model.children(of: RepoPath(rawValue: "src")).map(\.name) == ["kept.swift"])
        }
    }

    @Test(.timeLimit(.minutes(1))) func stalesBothParentsOfARename() async throws {
        try await withWatchedTree(files: ["a/x.txt", "b/keep.txt"]) { root, tree in
            try FileManager.default.moveItem(at: root.appendingPathComponent("a/x.txt"),
                                             to: root.appendingPathComponent("b/y.txt"))

            try await tree.awaitStale("a", "b")
            #expect(try await tree.model.children(of: RepoPath(rawValue: "a")).isEmpty)
            #expect(try await tree.model.children(of: RepoPath(rawValue: "b")).map(\.name) == ["keep.txt", "y.txt"])
        }
    }

    @Test(.timeLimit(.minutes(1))) func aThousandFileBurstStalesItsFolderInAFewChanges() async throws {
        try await withWatchedTree(files: ["many/.keep"]) { root, tree in
            for file in 0..<1_000 {
                try Data().write(to: root.appendingPathComponent("many/file-\(file).txt"))
            }

            try await tree.awaitStale("many")
            try await Task.sleep(for: .seconds(1))
            // One per 300 ms of quiet; a stall on a loaded machine can split the burst, so this is not exactly one.
            let changes = await tree.received.count
            #expect(changes <= 3, "\(changes) changes for one burst")
            #expect(try await tree.model.children(of: RepoPath(rawValue: "many")).count == 1_001)
        }
    }

    @Test(.timeLimit(.minutes(1))) func gitMetadataStalesNothing() async throws {
        try await withWatchedTree(files: [".git/HEAD"]) { root, tree in
            try Data([0x61]).write(to: root.appendingPathComponent(".git/index"))
            try await Task.sleep(for: .milliseconds(500))
            try Data().write(to: root.appendingPathComponent("after.txt"))

            try await tree.awaitStale(nil)
            #expect(await tree.received.first == .directories([nil, RepoPath(rawValue: "after.txt")]))
        }
    }

    /// Feeds the project watcher's changes to the model, as the app's refresh loop does, and records what it stales.
    private actor WatchedTree {
        let model: FileTreeModel
        private(set) var received: [FileTreeModel.Stale] = []
        private var tasks: [Task<Void, Never>] = []
        private var waiter: (Set<RepoPath?>, CheckedContinuation<Void, Never>)?

        init(root: URL) async throws {
            let model = FileTreeModel(root: root)
            self.model = model
            let stale = await model.staleListings()
            let changes = try FileWatcher.changes(in: [root])
            tasks = [
                Task { for await change in changes { await model.diskChanged(change) } },
                Task { [weak self] in for await listing in stale { await self?.record(listing) } },
            ]
        }

        func awaitStale(_ paths: String?...) async throws {
            let directories = Set(paths.map { $0.map(RepoPath.init(rawValue:)) })
            guard !covers(directories) else { return }
            await withCheckedContinuation { waiter = (directories, $0) }
        }

        func stop() {
            for task in tasks { task.cancel() }
        }

        private func record(_ stale: FileTreeModel.Stale) {
            received.append(stale)
            if let (directories, continuation) = waiter, covers(directories) {
                waiter = nil
                continuation.resume()
            }
        }

        private func covers(_ directories: Set<RepoPath?>) -> Bool {
            directories.allSatisfy { directory in received.contains { $0.includes(directory) } }
        }
    }

    private func withWatchedTree(
        files: [String] = [], _ body: (URL, WatchedTree) async throws -> Void
    ) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let tree = try await WatchedTree(root: root)
        do {
            try await body(root, tree)
        } catch {
            await tree.stop()
            throw error
        }
        await tree.stop()
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aberrant-file-tree-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
