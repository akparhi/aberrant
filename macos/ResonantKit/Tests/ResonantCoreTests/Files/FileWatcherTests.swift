import Foundation
import ResonantCore
import Testing

struct FileWatcherTests {
    @Test func seesAnInPlaceWriteInANestedDirectory() async throws {
        try await expectOneChange { file in
            try append(to: file)
        }
    }

    @Test func seesARenameInANestedDirectory() async throws {
        try await expectOneChange { file in
            let renamed = file.deletingLastPathComponent().appendingPathComponent("renamed.txt")
            try FileManager.default.moveItem(at: file, to: renamed)
        }
    }

    @Test func coalescesABurstIntoOneInvalidation() async throws {
        try await expectOneChange(writes: 4) { file in
            try append(to: file)
        }
    }

    private func expectOneChange(writes: Int = 1, _ mutate: @escaping @Sendable (URL) throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resonant-file-watch-\(UUID())")
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = nested.appendingPathComponent("file.txt")
        try Data().write(to: file)
        let changes = try FileWatcher.changes(in: root)
        let clock = ContinuousClock()
        try await withThrowingTaskGroup(of: [ContinuousClock.Instant].self) { group in
            group.addTask {
                var received: [ContinuousClock.Instant] = []
                for await _ in changes { received.append(clock.now) }
                return received
            }
            let lastWrite: ContinuousClock.Instant = try await withCheckedThrowingContinuation { continuation in
                // Other package tests can block the cooperative executor for longer than the debounce window.
                DispatchQueue.global().async {
                    continuation.resume(with: Result {
                        for _ in 1..<writes {
                            try mutate(file)
                            Thread.sleep(forTimeInterval: 0.06)
                        }
                        let lastWrite = clock.now
                        try mutate(file)
                        return lastWrite
                    })
                }
            }
            try await clock.sleep(for: .seconds(2))
            group.cancelAll()
            let received = try #require(try await group.next())
            #expect(received.count == 1)
            let first = try #require(received.first)
            #expect(first >= lastWrite.advanced(by: .milliseconds(300)))
        }
    }

    private func append(to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0x61]))
    }
}
