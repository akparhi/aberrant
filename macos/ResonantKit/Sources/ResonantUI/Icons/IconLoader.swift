import AppKit
import SwiftUI

@MainActor
public enum IconLoader {
    public static func image(named name: String) -> Image? {
        Bundle.module.image(forResource: NSImage.Name(name)).map(Image.init(nsImage:))
    }
}
