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

    @Test func coalescesABurstIntoOneInvalidation() {
        var scheduled: [(DispatchTimeInterval, DispatchWorkItem)] = []
        var emissions: [Int] = []
        var debounce = FileWatcher.Debounce { scheduled.append(($0, $1)) }

        for change in 1...4 {
            debounce.submit { emissions.append(change) }
        }
        #expect(emissions.isEmpty)
        #expect(scheduled.map(\.0) == Array(repeating: .milliseconds(300), count: 4))
        for (_, work) in scheduled { work.perform() }
        #expect(emissions == [4])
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
