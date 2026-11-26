import ResonantUI
import SwiftUI
import Testing

@MainActor
struct PanelLoaderTests {
    @Test(arguments: [true, false])
    func buildsContentOnlyWhenExpanded(isCollapsed: Bool) throws {
        var builtContent = false
        func makeContent() -> Text {
            builtContent = true
            return Text("Loaded")
        }

        let scene = GalleryScene("panel-loader", size: CGSize(width: 120, height: 40)) { theme in
            PanelLoader(isCollapsed: isCollapsed, content: makeContent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.chrome.surface.swiftUIColor)
        }
        _ = try GalleryRenderer.png(for: scene, theme: .oldestHouse)
        #expect(builtContent == !isCollapsed)
    }
}
