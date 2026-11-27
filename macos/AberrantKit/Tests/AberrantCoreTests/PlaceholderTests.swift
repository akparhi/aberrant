import AberrantCore
import Testing

struct PlaceholderTests {
    @Test func packageIsImportable() {
        #expect(Placeholder.packageName == "AberrantKit")
    }
}
