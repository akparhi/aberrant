import AppKit
import ResonantCore
import ResonantUI
import SwiftUI
import Testing

@MainActor
struct PrTabTests {
    @Test func rendersFileListAndDiffSideBySide() throws {
        let scene = GalleryScene("pr-tab-panes", size: CGSize(width: 1000, height: 480)) { _ in
            PRTabView(
                request: PullRequestFixtures.open.pullRequest,
                onOpenOnGitHub: {},
                files: { Color(red: 1, green: 0, blue: 0) },
                diff: { Color(red: 0, green: 0, blue: 1) }
            )
        }
        let bitmap = try #require(NSBitmapImageRep(data: GalleryRenderer.png(for: scene, theme: .oldestHouse)))
        let row = bitmap.pixelsHigh * 3 / 4
        let left = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 10, y: row)?.usingColorSpace(.sRGB))
        let right = try #require(bitmap.colorAt(x: bitmap.pixelsWide * 3 / 4, y: row)?.usingColorSpace(.sRGB))
        #expect(left.redComponent > 0.9 && left.blueComponent < 0.1, "The file list is on the left")
        #expect(right.blueComponent > 0.9 && right.redComponent < 0.1, "The diff fills the area beside the list")
    }
}
