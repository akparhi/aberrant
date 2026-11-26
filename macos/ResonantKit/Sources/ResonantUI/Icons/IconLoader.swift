import AppKit
import SwiftUI

@MainActor
public enum IconLoader {
    /// Draws through the asset catalog so the SVG renders as a vector at the frame's size; `Image(nsImage:)`
    /// rasterises it at its natural size first and the resample pushes edge pixels past the tint.
    public static func image(named name: String) -> Image? {
        Bundle.module.image(forResource: NSImage.Name(name)).map { _ in Image(name, bundle: .module) }
    }
}
