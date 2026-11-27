import Foundation
import AberrantCore
import Testing

@Suite("Todos.Tail") struct Todos_Tail {
    @Test func startsInTheLastFourMiBAndSkipsTheCutRecord() throws {
        try withLog { url in
            var history = Data("0\n".utf8)
            history.append(Data(repeating: 0x20, count: 4 * 1024 * 1024))
            history.append(Data("1\n2\n".utf8))
            try history.write(to: url)

            var tail = JSONLTail(url: url)
            let batch = try tail.read()
            #expect(batch.records == Data("2\n".utf8))
            #expect(!batch.didReset)
        }
    }

    @Test func keepsSkippingAnInitialFragmentUntilItsNewlineArrives() throws {
        try withLog { url in
            try Data(repeating: 0x20, count: 4 * 1024 * 1024 + 1).write(to: url)
            var tail = JSONLTail(url: url)
            #expect(try tail.read().records.isEmpty)

            try append(Data("1\n2\n".utf8), to: url)
            #expect(try tail.read().records == Data("2\n".utf8))
        }
    }

    @Test func emitsEachCompleteRecordOnceEvenWhenACharacterSpansWrites() throws {
        try withLog { url in
            let record = Data("\"café\"\n".utf8)
            let split = record.count - 3
            try (Data("1\n".utf8) + record.prefix(split)).write(to: url)
            var tail = JSONLTail(url: url)
            #expect(try tail.read().records == Data("1\n".utf8))
            #expect(try tail.read().records.isEmpty)

            try append(Data(record.suffix(from: split)), to: url)
            let batch = try tail.read()
            #expect(batch.records == record)
            #expect(!batch.didReset)
            #expect(try tail.read().records.isEmpty)
        }
    }

    @Test(arguments: ["2\n", "[2,3,4,5,6,7]\n"])
    func dropsOldStateAfterTruncationEvenIfTheFileHasRegrown(_ replacement: String) throws {
        try withLog { url in
            try Data("1\n{\"old\":".utf8).write(to: url)
            var tail = JSONLTail(url: url)
            #expect(try tail.read().records == Data("1\n".utf8))

            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.truncate(atOffset: 0)
            try file.write(contentsOf: Data(replacement.utf8))

            let batch = try tail.read()
            #expect(batch.didReset)
            #expect(batch.records == Data(replacement.utf8))
            #expect(try !tail.read().didReset)
        }
    }

    @Test func followsTheReplacementFileAtTheSamePath() throws {
        try withLog { url in
            let original = Data("1\n[2,".utf8)
            try original.write(to: url)
            var tail = JSONLTail(url: url)
            #expect(try tail.read().records == Data("1\n".utf8))

            try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("old"))
            let replacement = original + Data("3]\n".utf8)
            try replacement.write(to: url)

            let batch = try tail.read()
            #expect(batch.didReset)
            #expect(batch.records == replacement)
        }
    }

    @Test func reportsRemovalOnceAndReadsAFileCreatedLater() throws {
        try withLog { url in
            var tail = JSONLTail(url: url)
            #expect(try !tail.read().didReset)
            try Data("1\n".utf8).write(to: url)
            #expect(try tail.read().records == Data("1\n".utf8))

            try FileManager.default.removeItem(at: url)
            let batch = try tail.read()
            #expect(batch.didReset)
            #expect(batch.records.isEmpty)
            #expect(try !tail.read().didReset)

            try Data("2\n".utf8).write(to: url)
            #expect(try tail.read().records == Data("2\n".utf8))
        }
    }

    private func withLog(_ run: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try run(directory.appendingPathComponent("transcript.jsonl"))
    }

    private func append(_ data: Data, to url: URL) throws {
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: data)
    }
}
