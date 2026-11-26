import AppKit
import ResonantCore
@testable import ResonantUI
import Testing

@MainActor
struct SessionIconsTests {
    @Test func claudeKeepsItsBrandColorAcrossShippedPalettes() throws {
        let scene = try #require(GalleryScene.sessionIconsScenes.first)
        let bitmap = try SRGBBitmap(png: GalleryRenderer.png(for: scene, theme: .oldestHouse))
        let palettes = ThemeCatalog.defaults
        for (index, palette) in palettes.enumerated() {
            let top = index * bitmap.height / palettes.count
            let bottom = (index + 1) * bitmap.height / palettes.count
            let hasClaudeInk = (top..<bottom).contains { y in
                (0..<bitmap.width).contains { x in bitmap[x, y] == 0xD97757FF }
            }
            #expect(hasClaudeInk, "Claude #D97757 in \(palette.ghostty)")
        }
    }

    @Test(arguments: GalleryTheme.allCases)
    func codexShowsGradientWithOpenCorners(theme: GalleryTheme) throws {
        let scene = GalleryScene("codex", size: CGSize(width: 32, height: 32)) { _ in
            SessionIcon(launcher: WorkspaceFixtures.codex.id)
        }
        let bitmap = try SRGBBitmap(png: GalleryRenderer.png(for: scene, theme: theme))
        let opaque = (0..<bitmap.height).flatMap { y in
            (0..<bitmap.width).map { x in bitmap[x, y] }
        }.filter { $0 & 0xFF == 255 }
        let blues = opaque.filter { ($0 >> 8) & 0xFF >= 245 }
        #expect(blues.contains { $0 >> 24 >= 145 })
        #expect(blues.contains { $0 >> 24 <= 115 })
        #expect(!opaque.contains { $0 >> 24 >= 245 && ($0 >> 16) & 0xFF >= 245 && ($0 >> 8) & 0xFF >= 245 })
        for (x, y) in [(10, 10), (21, 10), (10, 21), (21, 21)] {
            #expect(bitmap[x * bitmap.width / 32, y * bitmap.height / 32] & 0xFF < 26)
        }
    }
}

private struct SRGBBitmap {
    private let context: CGContext
    private let bytes: UnsafeMutablePointer<UInt8>
    var width: Int { context.width }
    var height: Int { context.height }

    init(png: Data) throws {
        let image = try #require(NSBitmapImageRep(data: png)?.cgImage)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        bytes = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
    }

    subscript(x: Int, y: Int) -> UInt32 {
        let offset = y * context.bytesPerRow + x * 4
        return (0..<4).reduce(0) { ($0 << 8) | UInt32(bytes[offset + $1]) }
    }
}
