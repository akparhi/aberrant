import AppKit

/// The workspace window. Layout B has no titlebar of its own: the content draws the 38 pt title row flush
/// with the top, the system title is hidden, and the traffic lights sit inline at the row's left at the
/// centers the mock draws (z7betm). AppKit drags the window from the row's top 32 pt only.
final class ResonantWindow: NSWindow {
    static let titleRowHeight: CGFloat = 38

    /// Horizontal centers of the traffic lights, in points from the window's left edge.
    private static let trafficLights: [(NSWindow.ButtonType, CGFloat)] = [
        (.closeButton, 26), (.miniaturizeButton, 46), (.zoomButton, 66),
    ]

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
              let titlebar = standardWindowButton(.closeButton)?.superview else { return }

        for (type, centerX) in Self.trafficLights {
            guard let button = standardWindowButton(type) else { continue }
            let center = titlebar.convert(NSPoint(x: centerX, y: frame.height - Self.titleRowHeight / 2), from: nil)
            let origin = NSPoint(
                x: (center.x - button.frame.width / 2).rounded(),
                y: (center.y - button.frame.height / 2).rounded()
            )
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }
}
