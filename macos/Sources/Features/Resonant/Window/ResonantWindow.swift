import AppKit

/// The workspace window. Layout B has no titlebar of its own: the content draws the 38 pt title row flush
/// with the top, the system title is hidden, and the traffic lights sit inline at the row's left at the
/// centers and size the mock draws (z7betm). AppKit drags the window from the row's top 32 pt only.
final class ResonantWindow: NSWindow {
    static let titleRowHeight: CGFloat = 38

    private static let trafficLights: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    private static let trafficLightPitch: CGFloat = 20
    /// The close button's center in points from the window's left edge: beside the full sidebar (z7betm) and
    /// inside the 72 pt rail (Ix2xk).
    private static let firstCenterX: (sidebar: CGFloat, rail: CGFloat) = (26, 18)

    /// Follows the workspace state, which the window cannot observe itself.
    var isSidebarCollapsed = false {
        didSet { if isSidebarCollapsed != oldValue { placeTrafficLights() } }
    }

    /// The mock's lights are 12 pt; AppKit's are 14 pt. A 12 pt frame over native-size bounds scales AppKit's own
    /// drawing, so hover glyphs, Option-zoom, the fullscreen menu and the inactive and disabled looks stay native.
    private static let trafficLightDiameter: CGFloat = 12

    /// AppKit's button size, read once before the first shrink. Asking a button for its size during layout
    /// invalidates its SwiftUI host and loops the layout pass until AppKit throws.
    private var nativeTrafficLightSize: NSSize?

    init() {
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: min(1440, screen.width), height: min(900, screen.height)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "Resonant"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        tabbingMode = .disallowed
        isRestorable = false
        isReleasedWhenClosed = false
        nativeTrafficLightSize = standardWindowButton(.closeButton)?.frame.size
        center()
        placeTrafficLights()
    }

    // AppKit lays the titlebar out again on resize, key changes and fullscreen exit, and puts the lights back.
    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        placeTrafficLights()
    }

    private func placeTrafficLights() {
        guard !styleMask.contains(.fullScreen),
              let titlebar = standardWindowButton(.closeButton)?.superview,
              let nativeSize = nativeTrafficLightSize else { return }

        let diameter = Self.trafficLightDiameter
        let firstCenterX = isSidebarCollapsed ? Self.firstCenterX.rail : Self.firstCenterX.sidebar
        for (index, type) in Self.trafficLights.enumerated() {
            guard let button = standardWindowButton(type) else { continue }
            let centerX = firstCenterX + CGFloat(index) * Self.trafficLightPitch
            let center = titlebar.convert(NSPoint(x: centerX, y: frame.height - Self.titleRowHeight / 2), from: nil)
            let target = NSRect(
                x: (center.x - diameter / 2).rounded(),
                y: (center.y - diameter / 2).rounded(),
                width: diameter,
                height: diameter
            )
            if button.frame != target { button.frame = target }
            if button.bounds.size != nativeSize { button.setBoundsSize(nativeSize) }
        }
    }
}
