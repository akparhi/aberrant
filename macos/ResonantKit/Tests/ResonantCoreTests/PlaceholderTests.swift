import ResonantCore
import Testing

struct PlaceholderTests {
    @Test func packageIsImportable() {
        #expect(Placeholder.packageName == "ResonantKit")
    }
}
