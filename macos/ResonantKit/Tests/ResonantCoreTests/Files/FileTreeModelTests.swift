import Foundation
import ResonantCore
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

    @Test func appliesAndClearsBothSidesOfStatusByRelativePath() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a", "b"] {
            let folder = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data().write(to: folder.appendingPathComponent("same.swift"))
        }
        let model = FileTreeModel(root: root)
        let changed = RepoPath(rawValue: "a/same.swift")
        await model.updateStatus(GitStatus(
            staged: [GitChange(path: changed, kind: .added)],
            unstaged: [GitChange(path: changed, kind: .modified)]
        ))
        let entries = try await model.search("same")
        #expect(entries.map(\.path.rawValue) == ["a/same.swift", "b/same.swift"])
        let decorated = try #require(entries.first { $0.path == changed })
        #expect(decorated.staged == .added)
        #expect(decorated.unstaged == .modified)
        let clean = try #require(entries.first { $0.path != changed })
        #expect(clean.staged == nil && clean.unstaged == nil)

        await model.updateStatus(GitStatus(staged: [], unstaged: []))
        let refreshed = try await model.children(of: RepoPath(rawValue: "a"))
        let cleared = try #require(refreshed.first)
        #expect(cleared.path == changed && cleared.staged == nil && cleared.unstaged == nil)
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

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resonant-file-tree-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
