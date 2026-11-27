import Foundation
import AberrantCore
import Testing

@Suite("Contracts.Notes")
struct Contracts_Notes {
    @Test func notesRejectStaleUpdatesEvenWhenContentMatches() async throws {
        let project = ProjectID(rawValue: "aberrant")
        let other = ProjectID(rawValue: "other")
        let notes: any NotesService = FakeNotesService(contents: [project: NotesFixtures.scratchpad])
        let initial = try await notes.read(projectID: project)
        #expect(initial.content == NotesFixtures.scratchpad)
        let updated = try await notes.update(projectID: project, content: "Reviewed", baseRevision: initial.revision)
        #expect(updated.revision != initial.revision)
        await #expect(throws: NotesError.conflict) {
            try await notes.update(projectID: project, content: "Reviewed", baseRevision: initial.revision)
        }
        #expect(try await notes.read(projectID: project) == updated)
        #expect(try await notes.read(projectID: other).content.isEmpty)
    }

    @Test func notesAppendOncePerOperationKey() async throws {
        let project = ProjectID(rawValue: "aberrant")
        let other = ProjectID(rawValue: "other")
        let notes: any NotesService = FakeNotesService(contents: [project: "Draft\n"])
        let first = try await notes.append(projectID: project, text: "Review", operationKey: "first")
        let second = try await notes.append(projectID: project, text: "Review", operationKey: "second")
        let replay = try await notes.append(projectID: project, text: "Review", operationKey: "first")
        #expect(first.content == "Draft\nReview")
        #expect(second.content == "Draft\nReview\nReview")
        #expect(replay == first)
        #expect(try await notes.read(projectID: project) == second)
        #expect(try await notes.append(projectID: other, text: "Review", operationKey: "first").content == "Review")
    }
}
