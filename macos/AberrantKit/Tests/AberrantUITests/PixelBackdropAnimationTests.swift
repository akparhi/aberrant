import AppKit
@testable import AberrantUI
import SwiftUI
import Testing

/// The test process can't activate, so this window reports key the way a focused workspace window does.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

@MainActor
struct PixelBackdropAnimationTests {
    private func frames(in window: NSWindow, seconds: Double) async throws -> Set<Data> {
        let host = NSHostingView(rootView: PixelBackdrop())
        host.frame = NSRect(x: 0, y: 0, width: SidebarView.width, height: PixelBackdrop.height)
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        var frames = Set<Data>()
        for _ in 0..<Int(seconds / 0.05) {
            try await Task.sleep(for: .milliseconds(50))
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            frames.insert(try #require(bitmap.tiffRepresentation))
            if frames.count > 1 { break }
        }
        return frames
    }

    private func window(_ type: NSWindow.Type) -> NSWindow {
        let window = type.init(contentRect: NSRect(x: 0, y: 0, width: SidebarView.width, height: PixelBackdrop.height),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func backdropAnimatesInAKeyWindow() async throws {
        #expect(try await frames(in: window(KeyWindow.self), seconds: 10).count > 1)
    }

    @Test func backdropRestsInAWindowThatIsNotKey() async throws {
        #expect(try await frames(in: window(NSWindow.self), seconds: 3).count == 1)
    }
}
