import Foundation
import Testing
@testable import ResonantCore

struct FileWatcherTests {
    @Test func seesAnInPlaceWriteInANestedDirectory() async throws {
        try await expectInvalidation { file in
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data([0x61]))
        }
    }

    @Test func seesARenameInANestedDirectory() async throws {
        try await expectInvalidation { file in
            let renamed = file.deletingLastPathComponent().appendingPathComponent("renamed.txt")
            try FileManager.default.moveItem(at: file, to: renamed)
        }
    }

    @Test func coalescesAThousandFileBurstIntoOneChange() {
        var scheduled: [(DispatchTimeInterval, DispatchWorkItem)] = []
        var emissions: [FileWatcher.Change] = []
        let debounce = FileWatcher.Debounce { scheduled.append(($0, $1)) } emit: { emissions.append($0) }
        let paths = (0..<1_000).map { "/repo/src/file-\($0).swift" }

        for path in paths {
            debounce.submit(.paths([path]))
        }
        #expect(emissions.isEmpty)
        #expect(scheduled.allSatisfy { $0.0 == .milliseconds(300) })
        for (_, work) in scheduled { work.perform() }
        #expect(emissions == [.paths(Set(paths))])
    }

    @Test func aDroppedEventMakesTheBurstUnknown() {
        var scheduled: [DispatchWorkItem] = []
        var emissions: [FileWatcher.Change] = []
        let debounce = FileWatcher.Debounce { scheduled.append($1) } emit: { emissions.append($0) }

        debounce.submit(.paths(["/repo/a"]))
        debounce.submit(.unknown)
        debounce.submit(.paths(["/repo/b"]))
        for work in scheduled { work.perform() }
        #expect(emissions == [.unknown])
    }

    @Test(.timeLimit(.minutes(1))) func seesAFileRootThatDoesNotExistYetEachTimeItIsReplaced() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let packedRefs = root.appendingPathComponent("packed-refs")
        let lock = root.appendingPathComponent("packed-refs.lock")
        let live = root.appendingPathComponent("live")
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: false)
        var changes = try FileWatcher.changes(in: [packedRefs, live]).makeAsyncIterator()
        try await awaitLive(live, &changes)

        let reported = try #require(FileWatcher.realPath(root)) + "/packed-refs"
        for _ in 0..<2 {
            try Data([0x61]).write(to: lock)
            #expect(rename(lock.path, packedRefs.path) == 0)
            #expect(await changes.next() == .paths([reported]), "only packed-refs, not its lock beside it")
        }
    }

    @Test(.timeLimit(.minutes(1))) func reportsNothingUnderAnExcludedDirectory() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let objects = root.appendingPathComponent("objects")
        try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: false)
        var changes = try FileWatcher.changes(in: [root], excluding: [objects]).makeAsyncIterator()
        try await awaitLive(root, &changes)

        try Data().write(to: objects.appendingPathComponent("ab12"))
        try Data().write(to: root.appendingPathComponent("index"))
        var seen: Set<String> = []
        while !seen.contains(where: { $0.hasSuffix("/index") }) {
            guard case .paths(let paths) = await changes.next() else {
                Issue.record("Expected changed paths")
                return
            }
            seen.formUnion(paths)
        }
        #expect(!seen.contains { $0.contains("/objects") }, "\(seen)")
    }

    /// A stream can take a moment to start delivering; a first event shows it has.
    private func awaitLive(_ directory: URL, _ changes: inout AsyncStream<FileWatcher.Change>.Iterator) async throws {
        try Data().write(to: directory.appendingPathComponent("ping"))
        _ = await changes.next()
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resonant-file-watch-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func expectInvalidation(_ mutate: (URL) throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resonant-file-watch-\(UUID())")
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = nested.appendingPathComponent("file.txt")
        try Data().write(to: file)
        let changes = try FileWatcher.changes(in: [root])
        try mutate(file)

        let received = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var iterator = changes.makeAsyncIterator()
                return await iterator.next() != nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(15))
                return false
            }
            defer { group.cancelAll() }
            return await group.next() ?? false
        }
        #expect(received, "No invalidation arrived after the filesystem change")
    }
}
