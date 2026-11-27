import AppKit
import AberrantCore
import AberrantUI
import SwiftUI
import Testing

@MainActor
struct ProjectIconsTests {
    @Test(arguments: [false, true])
    func clipsImageAndFallbackToTheSameRoundedSquare(hasImage: Bool) throws {
        let project = Project(id: ProjectID(rawValue: "workspace"), name: "  Workspace",
                              cwd: URL(fileURLWithPath: "/workspace"), color: .named("purple"))
        let blue = NSColor(srgbRed: 0x20 / 255, green: 0x60 / 255, blue: 0xE0 / 255, alpha: 1)
        let artwork = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { bounds in
            blue.setFill()
            bounds.fill()
            return true
        }
        let scene = GalleryScene("project-icon-test", size: CGSize(width: 16, height: 16)) { _ in
            ProjectIconView(project: project, image: hasImage ? Image(nsImage: artwork).renderingMode(.template) : nil)
                .background(.black)
        }
        let theme = GalleryTheme.oldestHouse
        let bitmap = try #require(NSBitmapImageRep(data: GalleryRenderer.png(for: scene, theme: theme)))
        let artworkColor = ThemeColor(hex: 0x2060E0)
        let centerColor = hasImage ? artworkColor : theme.chrome.surface
        let backgroundColor = ThemeColor(hex: 0x000000)

        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel >= 3)
        func matches(_ expected: ThemeColor, x: Int, y: Int) -> Bool {
            var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
            bitmap.getPixel(&pixel, atX: x, y: y)
            return abs(pixel[0] - Int(expected.red)) < 20
                && abs(pixel[1] - Int(expected.green)) < 20
                && abs(pixel[2] - Int(expected.blue)) < 20
        }

        #expect(matches(backgroundColor, x: 0, y: 0))
        #expect(matches(backgroundColor, x: bitmap.pixelsWide - 1, y: 0))
        #expect(!matches(backgroundColor, x: bitmap.pixelsWide / 2, y: 1))
        let center = (bitmap.pixelsHigh / 4..<(bitmap.pixelsHigh * 3 / 4)).contains { y in
            (bitmap.pixelsWide / 4..<(bitmap.pixelsWide * 3 / 4)).contains { x in
                matches(centerColor, x: x, y: y)
            }
        }
        #expect(center, hasImage ? "Artwork keeps its original color" : "Tile shows an initial despite leading spaces")
    }
}
