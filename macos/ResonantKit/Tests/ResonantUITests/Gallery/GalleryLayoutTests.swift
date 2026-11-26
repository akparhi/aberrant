import Foundation
@testable import ResonantUI
import Testing

@MainActor
struct GalleryLayoutTests {
    /// At 90 pt tall the changes list's ScrollView collapses to zero height and reports an infinite frame.
    @Test func layoutOfCollapsedScrollViewEncodesWithFiniteFrames() throws {
        let scene = try #require(GalleryRegistry.standard["changes"])
        let layout = try GalleryLayoutDump.render(scene, theme: .noctis, size: CGSize(width: 320, height: 90)).layout
        #expect(layout.elements.allSatisfy { [$0.x, $0.y, $0.width, $0.height].allSatisfy(\.isFinite) })
        _ = try JSONEncoder().encode(layout)
    }
}
