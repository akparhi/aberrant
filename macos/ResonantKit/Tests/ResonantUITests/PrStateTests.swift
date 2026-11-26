import AppKit
import ResonantCore
import ResonantUI
import SwiftUI
import Testing

@MainActor
struct PrStateTests {
    @Test(arguments: GalleryTheme.allCases, [PullRequestState.open, .draft, .merged, .closed])
    func rendersIconInItsStateColor(theme: GalleryTheme, state: PullRequestState) throws {
        let expected: ThemeColor = switch state {
        case .open: theme.chrome.success
        case .draft: theme.chrome.mutedForeground
        case .merged: theme.chrome.merged
        case .closed: theme.chrome.danger
        }
        let scene = GalleryScene("pr-state-test", size: CGSize(width: 32, height: 32)) { _ in
            PRStateIcon(state: state)
        }
        let data = try GalleryRenderer.png(for: scene, theme: theme)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let pixels = (0..<bitmap.pixelsHigh).lazy.flatMap { y in
            (0..<bitmap.pixelsWide).lazy.compactMap { x in
                bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            }
        }
        #expect(pixels.contains { color in
            abs(color.redComponent - Double(expected.red) / 255) < 0.03 &&
            abs(color.greenComponent - Double(expected.green) / 255) < 0.03 &&
            abs(color.blueComponent - Double(expected.blue) / 255) < 0.03 &&
            color.alphaComponent > 0.95
        })
    }
}
