import AppKit
import SwiftUI

/// One accessibility element of a rendered gallery scene, in points from the scene's top-left corner.
public struct GalleryLayoutElement: Encodable {
    public let identifier: String?
    public let role: String
    public let label: String?
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let font: GalleryLayoutFont?
}

/// The font AppKit resolved for a static text element; `weight` is on the CSS 100...900 scale.
public struct GalleryLayoutFont: Encodable {
    public let family: String
    public let name: String
    public let size: Double
    public let weight: Int
}

public struct GalleryLayout: Encodable {
    public let scene: String
    public let theme: String
    public let width: Double
    public let height: Double
    public let scale: Double
    public let elements: [GalleryLayoutElement]
}

@MainActor
public enum GalleryLayoutDump {
    /// Renders `scene` at `size` and `scale` in an off-screen window and returns the PNG plus the frame of every
    /// accessibility element SwiftUI exposes.
    public static func render(
        _ scene: GalleryScene, theme: GalleryTheme, size: CGSize? = nil, scale: CGFloat = 2
    ) throws -> (png: Data, layout: GalleryLayout) {
        let size = size ?? scene.size
        let root = scene.view(theme)
            .frame(width: size.width, height: size.height)
            .environment(\.chromeTheme, theme.chrome)
            .environment(\.colorScheme, .dark)
        let view = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw GalleryRenderer.RenderError.noBitmap }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw GalleryRenderer.RenderError.noBitmap
        }

        // SwiftUI builds its accessibility tree only once an assistive client asks; this is the flag VoiceOver sets.
        NSApplication.shared.accessibilitySetValue(
            true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        var elements: [GalleryLayoutElement] = []
        collect(view.accessibilityChildren() ?? [], in: view, window: window, into: &elements)
        let layout = GalleryLayout(scene: scene.name, theme: theme.rawValue, width: size.width, height: size.height,
                                   scale: scale, elements: elements)
        return (png, layout)
    }

    /// SwiftUI's accessibility nodes implement the `NSAccessibility` methods without declaring the protocol,
    /// so they are read through Objective-C dynamic dispatch.
    private static func collect(_ children: [Any], in view: NSView, window: NSWindow,
                                into elements: inout [GalleryLayoutElement]) {
        for child in children {
            let node = child as AnyObject
            if let screen = node.accessibilityFrame?() {
                let local = view.convert(window.convertFromScreen(screen), from: nil)
                // A zero-height ScrollView reports (inf, -inf, 0, 0), which JSONEncoder rejects.
                guard [local.minX, local.minY, local.width, local.height].allSatisfy(\.isFinite) else {
                    collect(node.accessibilityChildren?() ?? [], in: view, window: window, into: &elements)
                    continue
                }
                let value = (node.accessibilityValue as (() -> Any?)?)?() as? String
                let texts: [String?] = [node.accessibilityLabel?() ?? nil, node.accessibilityTitle?() ?? nil, value]
                let role = node.accessibilityRole?()?.rawValue ?? ""
                let identifier = node.accessibilityIdentifier?() ?? ""
                elements.append(GalleryLayoutElement(
                    identifier: identifier.isEmpty ? nil : identifier,
                    role: role,
                    label: texts.compactMap { $0 }.first { !$0.isEmpty },
                    x: local.minX, y: local.minY, width: local.width, height: local.height,
                    font: role == NSAccessibility.Role.staticText.rawValue ? font(of: node, text: value) : nil
                ))
            }
            collect(node.accessibilityChildren?() ?? [], in: view, window: window, into: &elements)
        }
    }

    private static func font(of node: AnyObject, text: String?) -> GalleryLayoutFont? {
        guard let length = text.map({ ($0 as NSString).length }), length > 0,
              let string = node.accessibilityAttributedString?(for: NSRange(location: 0, length: length)) ?? nil,
              string.length > 0,
              let info = string.attributes(at: 0, effectiveRange: nil)[NSAttributedString.Key("AXFont")] as? [String: Any],
              let name = info["AXFontName"] as? String, let size = info["AXFontSize"] as? Double else { return nil }
        let family = info["AXFontFamily"] as? String ?? name
        return GalleryLayoutFont(family: family, name: name, size: size, weight: cssWeight(postScriptName: name))
    }

    /// Reads the weight from the PostScript style suffix (`Inter-SemiBold`, `.SFNS-Regular`), since system fonts
    /// cannot be re-created by name to ask for their traits.
    private static func cssWeight(postScriptName name: String) -> Int {
        let style = name.split(separator: "-").last.map { $0.lowercased() } ?? ""
        let weights: [(String, Int)] = [
            ("extralight", 200), ("ultralight", 200), ("semibold", 600), ("demibold", 600), ("extrabold", 800),
            ("ultrabold", 800), ("thin", 100), ("light", 300), ("medium", 500), ("bold", 700), ("heavy", 800),
            ("black", 900),
        ]
        return weights.first { style.contains($0.0) }?.1 ?? 400
    }
}
