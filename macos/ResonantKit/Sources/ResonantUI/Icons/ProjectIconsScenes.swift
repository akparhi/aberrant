import AppKit
import ResonantCore
import SwiftUI

extension GalleryScene {
    static let projectIconScenes = [GalleryScene("project-icons", size: CGSize(width: 220, height: 144)) { _ in
        ProjectIconsGallery()
    }]
}

private struct ProjectIconsGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(spacing: 12) {
            sample("Athena Web", source: "Favicon", image: artwork(isOverride: false))
            sample("Workspace", source: "Initial tile")
            sample("Resonant", source: "Override", image: artwork(isOverride: true))
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private func sample(_ name: String, source: String, image: Image? = nil) -> some View {
        let project = Project(id: ProjectID(rawValue: name), name: name,
                              cwd: URL(fileURLWithPath: "/workspace/\(name)"), color: .named("purple"))
        return HStack(spacing: 10) {
            ProjectIconView(project: project, image: image)
            Text(source).textStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func artwork(isOverride: Bool) -> Image {
        let background = NSColor((isOverride ? chrome.success : chrome.merged).swiftUIColor)
        let foreground = NSColor(chrome.surface.swiftUIColor)
        let image = NSImage(size: CGSize(width: 32, height: 32), flipped: false) { bounds in
            background.setFill()
            bounds.fill()
            foreground.setFill()
            let mark = bounds.insetBy(dx: 8, dy: 8)
            if isOverride {
                NSBezierPath(ovalIn: mark).fill()
            } else {
                let peak = NSBezierPath()
                peak.move(to: CGPoint(x: mark.minX, y: mark.minY))
                peak.line(to: CGPoint(x: mark.midX, y: mark.maxY))
                peak.line(to: CGPoint(x: mark.maxX, y: mark.minY))
                peak.close()
                peak.fill()
            }
            return true
        }
        return Image(nsImage: image)
    }
}
