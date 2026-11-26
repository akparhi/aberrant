import AppKit
import ResonantCore
import ResonantUI
import SwiftUI
import Testing

@MainActor
struct MergeButtonTests {
    @Test func confirmationCallsMergeOnlyOnSecondPress() async throws {
        let fixture = PullRequestFixtures.open
        let request = fixture.pullRequest
        let service = FakePullRequestService(fixtures: [fixture])
        var calls: [PullRequestMergeMethod] = []
        var mutation: Task<Void, Error>?
        let view = NSHostingView(rootView: MergeButton(settings: request.mergeSettings) { method in
            calls.append(method)
            mutation = Task {
                try await service.merge(request.summary.ref, method: method, expectedHead: request.headSHA)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading))
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: .borderless,
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderBack(nil)
        defer { window.close() }

        try await click(x: 90, in: window)
        #expect(calls.isEmpty)
        #expect(try await service.pullRequest(request.summary.ref).summary.state == .open)

        try await click(x: 90, in: window)
        let operation = try #require(mutation)
        try await operation.value
        #expect(calls == [.squash])
        #expect(try await service.pullRequest(request.summary.ref).summary.state == .merged)
    }

    private func click(x: CGFloat, in window: NSWindow) async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        let location = NSPoint(x: x, y: 40)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            window.sendEvent(event)
        }
        await Task.yield()
    }
}
