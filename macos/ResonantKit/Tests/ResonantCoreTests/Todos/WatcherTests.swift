import Foundation
import ResonantCore
import Testing

@Suite("Todos.Watcher") struct Todos_Watcher {
    @Test func seesLateDirectoryThenFileCreationAndRemoval() async throws {
        try await withWatchDirectory { directory in
            let updates = ClaudeTaskWatcher(directory: directory).updates()
            var iterator = updates.makeAsyncIterator()
            let initial = try await iterator.next()
            try #require(initial == .missing)

            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            _ = try await requireFiles([], from: &iterator)

            let file = directory.appending(path: "1.json")
            try Data("{}".utf8).write(to: file, options: .atomic)
            _ = try await requireFiles(["1.json"], from: &iterator)

            try FileManager.default.removeItem(at: file)
            _ = try await requireFiles([], from: &iterator)
        }
    }

    @Test func seesAnEditWithoutChangingTheFileList() async throws {
        try await withWatchDirectory { directory in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: "1.json")
            try Data(#"{"status":"pending"}"#.utf8).write(to: file)

            let updates = ClaudeTaskWatcher(directory: directory).updates()
            var iterator = updates.makeAsyncIterator()
            _ = try await requireFiles(["1.json"], from: &iterator)

            let edited = Data(#"{"status":"completed"}"#.utf8)
            try edited.write(to: file)
            let files = try await requireFiles(["1.json"], from: &iterator)
            let updated = try #require(files.first)
            #expect(try Data(contentsOf: updated) == edited)
        }
    }

    private func requireFiles(
        _ names: [String],
        from iterator: inout AsyncThrowingStream<ClaudeTaskWatcher.Snapshot, Error>.Iterator
    ) async throws -> [URL] {
        while let snapshot = try await iterator.next() {
            if case .present(let files) = snapshot, files.map(\.lastPathComponent) == names { return files }
        }
        throw WatchFailure.streamEnded
    }

    private enum WatchFailure: Error { case streamEnded, noUpdate }

    private func withWatchDirectory(_ test: @escaping @Sendable (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "tasks/list", directoryHint: .isDirectory)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await test(directory) }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw WatchFailure.noUpdate
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }
}
