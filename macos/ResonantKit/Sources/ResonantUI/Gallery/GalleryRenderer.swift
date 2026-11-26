import AppKit
import SwiftUI

@MainActor
public enum GalleryRenderer {
    public enum RenderError: LocalizedError {
        case noBitmap

        public var errorDescription: String? { "Off-screen rendering produced no PNG bitmap." }
    }

    public static func png(for scene: GalleryScene, theme: GalleryTheme) throws -> Data {
        let size = scene.size
        let root = scene.view(theme)
            .frame(width: size.width, height: size.height)
            .environment(\.chromeTheme, theme.chrome)
            .environment(\.colorScheme, .dark)
        let view = NSHostingView(rootView: root)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        // A view with no window caches in Generic RGB, which shifts every byte; PNG readers ignore the ICC tag.
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB) else {
            throw RenderError.noBitmap
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw RenderError.noBitmap
        }
        return png
    }
}
