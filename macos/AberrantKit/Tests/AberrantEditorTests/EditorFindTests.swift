import Foundation
import AberrantEditor
import Testing

struct EditorFindTests {
    @Test func literalMatchesUseEditorOffsets() {
        var search = EditorFind()
        search.search("[id]", in: "🦊 [ID] [id]")

        #expect(search.matches == [NSRange(location: 3, length: 4), NSRange(location: 8, length: 4)])
        #expect(search.currentMatch == NSRange(location: 3, length: 4))
        #expect(search.ordinal == 1)
    }

    @Test func navigationWrapsInBothDirectionsAndClearsTheNoticeOnTheNextStep() {
        var search = EditorFind()
        search.search("hit", in: "hit hit hit")

        search.move(.previous)
        #expect(search.ordinal == 3)
        #expect(search.currentMatch == NSRange(location: 8, length: 3))
        #expect(search.wrap == .bottom)

        search.move(.next)
        #expect(search.ordinal == 1)
        #expect(search.wrap == .top)

        search.move(.next)
        #expect(search.ordinal == 2)
        #expect(search.wrap == nil)
    }

    @Test func changingTheQueryOrDocumentClearsStaleMatches() {
        var search = EditorFind()
        search.search("hit", in: "hit hit")
        search.move(.previous)

        search.search("hit", in: "miss")
        search.move(.next)
        #expect(search.query == "hit")
        #expect(search.matches.isEmpty)
        #expect(search.currentMatch == nil)
        #expect(search.ordinal == nil)
        #expect(search.wrap == nil)

        search.search("miss", in: "miss")
        #expect(search.currentMatch == NSRange(location: 0, length: 4))
        search.search("", in: "miss")
        #expect(search.currentMatch == nil)
        #expect(search.matches.isEmpty)
    }
}
