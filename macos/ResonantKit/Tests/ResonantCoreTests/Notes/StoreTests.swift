import Foundation
import ResonantCore
import Testing

@Suite("Notes.Store")
struct Notes_StoreTests {
    @Test func savePreservesAnUnreportedOutsideEditAndTheDraft() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store(initial: "original")
        try await store.editDraft(projectID: fixture.id, content: "draft")
        try fixture.replace("outside")

        await #expect(throws: NotesError.conflict) {
            try await store.saveDraft(projectID: fixture.id)
        }
        #expect(try fixture.disk() == "outside")
        let states = try await store.states(projectID: fixture.id)
        var iterator = states.makeAsyncIterator()
        let conflict = try #require(await iterator.next())
        #expect(conflict.document.content == "draft")
        guard case .conflict(let disk) = conflict.saveState else {
            Issue.record("Expected both versions in the conflict")
            return
        }
        #expect(disk?.content == "outside")
        await #expect(throws: NotesError.conflict) {
            try await store.update(projectID: fixture.id, content: "agent", baseRevision: conflict.document.revision)
        }
        await #expect(throws: NotesError.conflict) {
            try await store.append(projectID: fixture.id, text: "agent", operationKey: "append")
        }
        try await store.resolveConflict(projectID: fixture.id, keeping: .keepDraft, displayedDisk: disk)
        #expect(try fixture.disk() == "draft")
    }

    @Test func lateWatcherDoesNotLetAnUpdateOverwriteAnOutsideReplacement() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store(initial: "original")
        let base = try await store.read(projectID: fixture.id)
        try fixture.replace("outside")

        await #expect(throws: NotesError.conflict) {
            try await store.update(projectID: fixture.id, content: "agent", baseRevision: base.revision)
        }
        #expect(try await store.read(projectID: fixture.id).content == "outside")
        #expect(try fixture.disk() == "outside")
    }

    @Test func watcherReloadsAtomicReplacementAndThenAnInPlaceEdit() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store(initial: "original")
        let states = try await store.states(projectID: fixture.id)
        try fixture.replace("replacement")
        let reloaded = await nextState(in: states) { $0.document.content == "replacement" }
        #expect(reloaded?.saveState == .saved)

        let file = try FileHandle(forWritingTo: fixture.note)
        try file.seekToEnd()
        try file.write(contentsOf: Data(" in place".utf8))
        try file.close()
        let edited = await nextState(in: states) { $0.document.content == "replacement in place" }
        #expect(edited?.saveState == .saved)
    }

    @Test func watcherReportsBothVersionsAndUserCanUseDisk() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store(initial: "original")
        let states = try await store.states(projectID: fixture.id)
        try await store.editDraft(projectID: fixture.id, content: "draft")
        try fixture.replace("outside")

        let conflict = try #require(await nextState(in: states) {
            if case .conflict = $0.saveState { return true }
            return false
        })
        #expect(conflict.document.content == "draft")
        guard case .conflict(let disk) = conflict.saveState else { return }
        #expect(disk?.content == "outside")
        try fixture.replace("newer outside edit")
        await #expect(throws: NotesError.conflict) {
            try await store.resolveConflict(projectID: fixture.id, keeping: .keepDraft, displayedDisk: disk)
        }
        #expect(try fixture.disk() == "newer outside edit")
        let latest = NotesDocument(content: "newer outside edit").snapshot
        try await store.resolveConflict(projectID: fixture.id, keeping: .useDisk, displayedDisk: latest)
        #expect(try await store.read(projectID: fixture.id) == latest)
        #expect(try fixture.disk() == "newer outside edit")
    }

    @Test func sameContentWithStaleBaseIsRejected() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store(initial: "original")
        let base = try await store.read(projectID: fixture.id)
        let updated = try await store.update(projectID: fixture.id, content: "updated", baseRevision: base.revision)

        await #expect(throws: NotesError.conflict) {
            try await store.update(projectID: fixture.id, content: updated.content, baseRevision: base.revision)
        }
        #expect(try fixture.disk() == "updated")
    }

    @Test func readDoesNotSaveAndAutosavePersistsTheLatestDraft() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store()
        let states = try await store.states(projectID: fixture.id)
        try await store.editDraft(projectID: fixture.id, content: "first")
        try await store.editDraft(projectID: fixture.id, content: "latest")

        #expect(try await store.read(projectID: fixture.id).content == "latest")
        let saved = await nextState(in: states) { $0.document.content == "latest" && $0.saveState == .saved }
        #expect(saved != nil)
        #expect(try fixture.disk() == "latest")
    }

    @Test func appendingUsesTheLiveDraftAndReplayReturnsTheOriginalReceipt() async throws {
        let fixture = try Fixture()
        let store = try await fixture.store(initial: "original")
        try await store.editDraft(projectID: fixture.id, content: "draft")
        let appended = try await store.append(projectID: fixture.id, text: "agent", operationKey: "append")
        _ = try await store.append(projectID: fixture.id, text: "second", operationKey: "next")
        let replay = try await store.append(projectID: fixture.id, text: "agent", operationKey: "append")
        #expect(appended.content == "draft\nagent")
        #expect(replay == appended)
        #expect(try fixture.disk() == "draft\nagent\nsecond")
    }

    @Test func repositoryStaysCleanAndTrackedScratchpadsAreLeftAlone() async throws {
        let fixture = try Fixture(git: true)
        let store = try await fixture.store()
        let base = try await store.read(projectID: fixture.id)
        #expect(!FileManager.default.fileExists(atPath: fixture.note.deletingLastPathComponent().path))
        let saved = try await store.update(projectID: fixture.id, content: "private", baseRevision: base.revision)
        let ignore = fixture.note.deletingLastPathComponent().appending(path: ".gitignore")
        #expect(try String(contentsOf: ignore, encoding: .utf8) == "*\n")
        #expect(try fixture.git(["status", "--porcelain", "--untracked-files=all"]) == "")

        _ = try fixture.git(["add", "--force", "--", ".resonant/scratchpad.md"])
        await #expect(throws: NotesStore.StoreError.self) {
            try await store.update(projectID: fixture.id, content: "new", baseRevision: saved.revision)
        }
        #expect(try fixture.disk() == "private")
    }

    private func nextState(
        in states: AsyncStream<NotesStore.State>, matching predicate: @escaping @Sendable (NotesStore.State) -> Bool
    ) async -> NotesStore.State? {
        await withTaskGroup(of: NotesStore.State?.self) { group in
            group.addTask {
                for await state in states where predicate(state) { return state }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(15))
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    private final class Fixture {
        let id = ProjectID(rawValue: "fixture")
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let isGit: Bool

        init(git: Bool = false) throws {
            isGit = git
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if git { _ = try self.git(["init", "--quiet"]) }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        var note: URL {
            NotesDocument.fileURL(projectDirectory: directory, isGitRepository: isGit, applicationSupportDirectory: directory)
        }

        func store(initial: String? = nil) async throws -> NotesStore {
            if let initial { try replace(initial) }
            let store = NotesStore(applicationSupportDirectory: directory)
            try await store.register(projectID: id, directory: directory, isGitRepository: isGit)
            return store
        }

        func replace(_ text: String) throws {
            try FileManager.default.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: note, options: .atomic)
        }

        func disk() throws -> String { try String(contentsOf: note, encoding: .utf8) }

        func git(_ arguments: [String]) throws -> String {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", directory.path] + arguments
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
            return try #require(String(bytes: data, encoding: .utf8))
        }
    }
}
