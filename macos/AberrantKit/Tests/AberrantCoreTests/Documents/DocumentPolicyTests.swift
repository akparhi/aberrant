import Foundation
import AberrantCore
import Testing

@MainActor
struct DocumentPolicyTests {
    private final class Editor {}

    @Test func keepsThreeMostRecentlySelectedCleanEditors() {
        let policy = DocumentPolicy<Editor>()
        let tabs = (0..<6).map { _ in TabID(rawValue: UUID()) }
        for tab in tabs.prefix(3) {
            policy.activate(tab) { _ in Editor() }
        }
        policy.activate(tabs[0]) { _ in
            Issue.record("Selecting a live editor should reuse it")
            return Editor()
        }
        policy.activate(tabs[3]) { _ in Editor() }
        #expect(policy.liveTabIDs == Set([tabs[0], tabs[2], tabs[3]]))

        for tab in tabs.suffix(2) {
            policy.activate(tab) { _ in Editor() }
        }
        #expect(policy.liveTabIDs == Set(tabs.suffix(3)))
    }

    @Test func keepsFourDirtyEditorsInAdditionToThreeCleanEditors() {
        let policy = DocumentPolicy<Editor>()
        let dirty = (0..<4).map { _ in TabID(rawValue: UUID()) }
        let clean = (0..<4).map { _ in TabID(rawValue: UUID()) }
        for tab in dirty {
            policy.activate(tab) { _ in Editor() }
            policy.setDirty(true, for: tab)
        }
        for tab in clean {
            policy.activate(tab) { _ in Editor() }
        }
        #expect(policy.liveTabIDs == Set(dirty + clean.suffix(3)))

        policy.setDirty(false, for: dirty[0])
        #expect(policy.liveTabIDs == Set(dirty.dropFirst() + clean.suffix(3)))

        policy.activate(dirty[1]) { _ in Editor() }
        policy.setDirty(false, for: dirty[1])
        #expect(policy.liveTabIDs == Set(dirty.dropFirst() + clean.suffix(2)))
    }

    @Test func releasedEditorDeallocatesAndRestoresOnlyViewState() {
        let policy = DocumentPolicy<Editor>()
        let tab = TabID(rawValue: UUID())
        let state = DocumentViewState(selection: NSRange(location: 12, length: 4), scrollX: 8, scrollY: 120)
        weak var released = policy.activate(tab) { _ in Editor() }
        #expect(released != nil)
        policy.updateViewState(state, for: tab)

        for _ in 0..<3 {
            policy.activate(TabID(rawValue: UUID())) { _ in Editor() }
        }
        #expect(released == nil)
        policy.activate(tab) { restored in
            #expect(restored == state)
            return Editor()
        }
    }

    @Test(arguments: [false, true]) func closingDiscardsEditorAndViewState(releaseBeforeClosing: Bool) {
        let policy = DocumentPolicy<Editor>()
        let tab = TabID(rawValue: UUID())
        weak var closed = policy.activate(tab) { _ in Editor() }
        #expect(closed != nil)
        policy.updateViewState(DocumentViewState(selection: NSRange(location: 12, length: 4)), for: tab)
        if releaseBeforeClosing {
            for _ in 0..<3 {
                policy.activate(TabID(rawValue: UUID())) { _ in Editor() }
            }
            #expect(closed == nil)
        } else {
            policy.setDirty(true, for: tab)
        }

        policy.close(tab)
        #expect(closed == nil)
        policy.activate(tab) { restored in
            #expect(restored == DocumentViewState())
            return Editor()
        }
    }
}
