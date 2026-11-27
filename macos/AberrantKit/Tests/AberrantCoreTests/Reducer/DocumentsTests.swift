import Foundation
import AberrantCore
import Testing

extension Reducer {
    @Suite struct Documents {
        private let project = WorkspaceFixtures.aberrant.id
        private let docs = WorkspaceFixtures.docs.id
        private let readme = TabContent.file(RepoPath(rawValue: "README.md"))
        private let license = TabContent.file(RepoPath(rawValue: "LICENSE"))
        private let staged = TabContent.diff(RepoPath(rawValue: "README.md"), staged: true)

        @Test func openingReplacesTheProjectPreviewInPlace() throws {
            var state = workspace()
            _ = reduce(&state, .open(project, readme, pin: false, origin: nil))
            let preview = try #require(state.tabs[project]?.first)
            #expect(preview.isPreview)
            let neighbor = TabID(rawValue: UUID())
            _ = reduce(&state, .newTab(project, license, id: neighbor))
            _ = reduce(&state, .open(docs, readme, pin: false, origin: nil))
            let otherProjectTabs = try #require(state.tabs[docs])

            let effects = reduce(&state, .open(project, staged, pin: false, origin: neighbor))
            let replacement = try #require(state.tabs[project]?.first)

            #expect(replacement.id != preview.id)
            #expect(replacement.content == staged)
            #expect(replacement.origin == neighbor)
            #expect(replacement.isPreview)
            #expect(state.tabs[project]?.map(\.id) == [replacement.id, neighbor])
            #expect(state.tabs[docs] == otherProjectTabs)
            #expect(state.selectedProject == project)
            #expect(state.selectedTab[project] == replacement.id)
            #expect(effects == [.discard(preview.id), .materialize(replacement.id), .show(replacement.id), .persist])
        }

        @Test func openingAnExistingTabReselectsItAndNeverDuplicatesOrUnpinsIt() throws {
            var state = workspace()
            _ = reduce(&state, .open(project, readme, pin: false, origin: nil))
            let original = try #require(state.selectedTab[project])
            _ = reduce(&state, .open(docs, readme, pin: false, origin: nil))

            let pinned = reduce(&state, .open(project, readme, pin: true, origin: nil))

            #expect(state.selectedProject == project)
            #expect(state.selectedTab[project] == original)
            #expect(state.tabs[project]?.map(\.id) == [original])
            #expect(state.tabs[project]?.first?.isPreview == false)
            #expect(pinned == [.show(original), .persist])

            let reopened = reduce(&state, .open(project, readme, pin: false, origin: nil))
            #expect(reopened.isEmpty)
            #expect(state.tabs[project]?.first?.isPreview == false)
        }

        @Test func pinningAnOpenDiffKeepsTheStagedAndUnstagedVersionsSeparate() throws {
            var state = workspace()
            _ = reduce(&state, .open(project, staged, pin: false, origin: nil))
            let original = try #require(state.selectedTab[project])
            #expect(reduce(&state, .pinTab(original)) == [.persist])

            let unstaged = TabContent.diff(RepoPath(rawValue: "README.md"), staged: false)
            _ = reduce(&state, .open(project, unstaged, pin: false, origin: nil))
            let tabs = try #require(state.tabs[project])
            #expect(tabs.map(\.content) == [staged, unstaged])
            #expect(tabs.map(\.isPreview) == [false, true])
        }

        @Test func editingPinsAPreviewAndClosingItRequiresConfirmation() throws {
            var state = workspace()
            _ = reduce(&state, .open(project, readme, pin: false, origin: nil))
            let editedID = try #require(state.selectedTab[project])
            #expect(reduce(&state, .setUnsavedEdits(editedID, true)) == [.persist])
            _ = reduce(&state, .open(project, license, pin: false, origin: nil))
            let beforeClose = state
            let edited = try #require(state.tabs[project]?.first)
            #expect(edited.id == editedID)
            #expect(edited.hasUnsavedEdits)
            #expect(!edited.isPreview)

            #expect(reduce(&state, .closeTab(editedID, discardEdits: false)) == [.confirmDiscardEdits(editedID)])
            #expect(state == beforeClose)
            #expect(reduce(&state, .closeTab(editedID, discardEdits: true)).contains(.discard(editedID)))
            #expect(state.tabs[project]?.map(\.content) == [license])
        }

        @Test func savingDoesNotTurnAPinnedTabBackIntoAPreview() throws {
            var state = workspace()
            _ = reduce(&state, .open(project, readme, pin: false, origin: nil))
            let original = try #require(state.selectedTab[project])
            _ = reduce(&state, .setUnsavedEdits(original, true))
            _ = reduce(&state, .setUnsavedEdits(original, false))
            _ = reduce(&state, .open(project, license, pin: false, origin: nil))

            let saved = try #require(state.tabs[project]?.first)
            #expect(saved.id == original)
            #expect(!saved.hasUnsavedEdits)
            #expect(!saved.isPreview)
        }

        private func workspace() -> WorkspaceState {
            WorkspaceState(projects: WorkspaceFixtures.config.projects, theme: WorkspaceFixtures.oldestHouse)
        }
    }
}
