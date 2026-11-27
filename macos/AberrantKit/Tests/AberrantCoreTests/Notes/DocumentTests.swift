import Foundation
import AberrantCore
import Testing

@Suite("Notes.Document")
struct Notes_DocumentTests {
    @Test func updateRequiresTheCurrentRevisionEvenWhenContentMatches() throws {
        let initial = NotesDocument(content: "Draft")
        let updated = try initial.updating(content: "Reviewed", baseRevision: initial.snapshot.revision)
        #expect(updated.snapshot.content == "Reviewed")
        #expect(updated.snapshot.revision != initial.snapshot.revision)
        #expect(NotesDocument(content: "Reviewed").snapshot.revision == updated.snapshot.revision)

        #expect(throws: NotesError.conflict) {
            try updated.updating(content: "Reviewed", baseRevision: initial.snapshot.revision)
        }
    }

    @Test(arguments: [
        ("", "Review"),
        ("Draft", "Draft\nReview"),
        ("Draft\n", "Draft\nReview"),
        ("Draft\r\n", "Draft\r\nReview"),
    ])
    func appendStartsOnItsOwnLine(content: String, expected: String) {
        let appended = NotesDocument(content: content).appending("Review")
        #expect(appended.snapshot.content == expected)
    }

    @Test func repositoryScratchpadLivesUnderTheConfiguredDirectory() {
        let url = NotesDocument.fileURL(
            projectDirectory: URL(fileURLWithPath: "/work/repo/subproject", isDirectory: true),
            isGitRepository: true,
            applicationSupportDirectory: URL(fileURLWithPath: "/test/support", isDirectory: true)
        )
        #expect(url.path == "/work/repo/subproject/.aberrant/scratchpad.md")
    }

    @Test func plainFoldersGetStableDistinctPathsInApplicationSupport() {
        let support = URL(fileURLWithPath: "/test/support", isDirectory: true)
        let first = NotesDocument.fileURL(
            projectDirectory: URL(fileURLWithPath: "/work/a/project", isDirectory: true),
            isGitRepository: false,
            applicationSupportDirectory: support
        )
        let same = NotesDocument.fileURL(
            projectDirectory: URL(fileURLWithPath: "/work/a/../a/project", isDirectory: true),
            isGitRepository: false,
            applicationSupportDirectory: support
        )
        let other = NotesDocument.fileURL(
            projectDirectory: URL(fileURLWithPath: "/work/b/project", isDirectory: true),
            isGitRepository: false,
            applicationSupportDirectory: support
        )
        #expect(first.deletingLastPathComponent().deletingLastPathComponent().path == "/test/support/aberrant/projects")
        #expect(first.lastPathComponent == "scratchpad.md")
        #expect(first == same)
        #expect(first != other)
    }
}
