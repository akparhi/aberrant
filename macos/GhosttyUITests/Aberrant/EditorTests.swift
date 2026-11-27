import AppKit
import CoreMedia
import ScreenCaptureKit
import XCTest

final class EditorTests: AberrantUITestCase {
    private static let source = "import SwiftUI\n\nstruct ProjectRow: View {\n    var body: some View { Text(\"row\") }\n}\n"
    private static let readme = "# Fixture\n"
    /// 2,000 lines, the size PLAN's keystroke-to-glyph budget names. Each line is long so an insertion at its
    /// start shifts many glyphs, which a blinking caret alone never does.
    private static let long = (1...2000).map {
        String(format: "let line%04d = \"the quick brown fox jumps over the lazy dog, again and again\"", $0)
    }.joined(separator: "\n") + "\n"

    private struct TimedOut: Error, CustomStringConvertible {
        let description: String
    }

    private struct Workspace {
        let app: XCUIApplication
        let window: XCUIElement
        let project: URL

        // SwiftUI flattens the panel and the tab strip into the window, so the identifier marks each tab instead.
        private var tabs: XCUIElementQuery { window.buttons.matching(identifier: "aberrant.tab-strip") }
        func row(_ name: String) -> XCUIElement {
            window.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'aberrant.tab-strip'", name)).firstMatch
        }
        func tab(_ title: String) -> XCUIElement { tabs[title].firstMatch }
        var fileTabs: XCUIElementQuery {
            tabs.matching(NSPredicate(format: "(label ENDSWITH '.swift' OR label ENDSWITH '.md') AND NOT label BEGINSWITH 'Close '"))
        }
        /// The editor is the one text view whose text is a fixture file; terminals expose text views too.
        func editor(showing text: String) -> XCUIElement {
            window.textViews.matching(NSPredicate(format: "value BEGINSWITH %@", String(text.prefix(40)))).firstMatch
        }
        /// Clicks the visible part of a text view; a long file's view is far taller than the window, so its center is off screen.
        func focus(_ editor: XCUIElement) {
            let visible = editor.frame.intersection(window.frame)
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX - window.frame.minX, dy: visible.midY - window.frame.minY)).click()
        }
        func disk(_ path: String) -> String {
            (try? String(contentsOf: project.appendingPathComponent(path), encoding: .utf8)) ?? ""
        }
    }

    @MainActor
    private func launchWorkspace() throws -> Workspace {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("p3-15c-\(UUID().uuidString)")
        let home = directory.appendingPathComponent("home")
        let project = directory.appendingPathComponent("project")
        let config = home.appendingPathComponent("ghostty/config.ghostty")
        let defaultsSuite = "AberrantUITests.\(directory.lastPathComponent)"
        let app = XCUIApplication()
        for dir in [config.deletingLastPathComponent(), home.appendingPathComponent("config"),
                    home.appendingPathComponent("state"), project.appendingPathComponent("Sources")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        addTeardownBlock { @MainActor in
            if app.state != .notRunning { app.terminate() }
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuite)
            try? FileManager.default.removeItem(at: directory)
        }

        try "window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\n"
            .write(to: config, atomically: true, encoding: .utf8)
        try #"""
        {"projects":[{"name":"files","cwd":"\#(project.path)","color":"purple"},{"name":"other","cwd":"\#(directory.path)","color":"blue"}]}
        """#
            .write(to: home.appendingPathComponent("config/aberrant.json"), atomically: true, encoding: .utf8)
        try Self.source.write(to: project.appendingPathComponent("Sources/ProjectRow.swift"), atomically: true, encoding: .utf8)
        try Self.readme.write(to: project.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try Self.long.write(to: project.appendingPathComponent("Long.swift"), atomically: true, encoding: .utf8)

        app.launchArguments = ["--config-default-files=false", "--config-file=\(config.path)"]
        app.launchEnvironment["GHOSTTY_CONFIG_PATH"] = config.path
        app.launchEnvironment["GHOSTTY_USER_DEFAULTS_SUITE"] = defaultsSuite
        app.launchEnvironment["ABERRANT_HOME"] = home.path
        app.launchEnvironment["XDG_CONFIG_HOME"] = home.path
        app.launchEnvironment["ZDOTDIR"] = directory.path
        app.launchEnvironment["LLVM_PROFILE_FILE"] = directory.appendingPathComponent("%p.profraw").path
        app.launch()

        let window = app.windows.containing(.any, identifier: "aberrant.workspace").firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), "The workspace window should open")
        // An XCTest launch also opens a stock window, which would compete for key focus.
        let stock = app.windows["TerminalWindowRestoration"]
        if stock.waitForExistence(timeout: 2) { stock.buttons[XCUIIdentifierCloseWindow].click() }
        let workspace = Workspace(app: app, window: window, project: project)
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(workspace.row("Sources").waitForExistence(timeout: 10), "⇧⌘E should show the Files tree")
        return workspace
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { throw TimedOut(description: "Timed out waiting until \(what)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func report(_ name: String, _ text: String) {
        print("Editor \(name): \(text)")
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func screenshot(_ workspace: Workspace, _ name: String) {
        let attachment = XCTAttachment(screenshot: workspace.window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSingleClickPreviewsAndTheNextClickReplacesIt() throws {
        let workspace = try launchWorkspace()
        workspace.row("README.md").click()
        try waitUntil("README.md opens as a preview") { workspace.tab("README.md").value as? String == "Preview" }
        XCTAssertTrue(workspace.editor(showing: Self.readme).waitForExistence(timeout: 5), "The editor shows README.md")

        workspace.row("Sources").click()
        XCTAssertTrue(workspace.row("ProjectRow.swift").waitForExistence(timeout: 5), "Sources expands")
        workspace.row("ProjectRow.swift").click()
        try waitUntil("ProjectRow.swift replaces the preview") {
            workspace.tab("ProjectRow.swift").value as? String == "Preview" && !workspace.tab("README.md").exists
        }
        XCTAssertEqual(workspace.fileTabs.count, 1, "One preview tab at a time")
        XCTAssertTrue(workspace.editor(showing: Self.source).waitForExistence(timeout: 5), "The editor shows ProjectRow.swift")
        screenshot(workspace, "Preview replaced")
        report("single-click", "README.md opened as a preview; a click on ProjectRow.swift replaced it")
    }

    @MainActor
    func testDoubleClickPinsTheTab() throws {
        let workspace = try launchWorkspace()
        workspace.row("README.md").doubleClick()
        try waitUntil("a double click opens a pinned tab") {
            workspace.tab("README.md").exists && workspace.tab("README.md").value as? String == ""
        }
        workspace.row("Long.swift").click()
        try waitUntil("the next single click opens a preview beside the pinned tab") {
            workspace.tab("Long.swift").value as? String == "Preview"
        }
        XCTAssertEqual(workspace.tab("README.md").value as? String, "", "The pinned tab stays pinned")
        XCTAssertEqual(workspace.fileTabs.count, 2)
        screenshot(workspace, "Pinned and preview")
        report("double-click", "a double click pinned README.md; a single click on Long.swift added a preview beside it")
    }

    @MainActor
    func testTypingPinsThePreviewAndCommandSSaves() throws {
        let workspace = try launchWorkspace()
        let app = workspace.app
        workspace.row("README.md").click()
        let editor = workspace.editor(showing: Self.readme)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        workspace.focus(editor)
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("typed by hand\n")
        try waitUntil("typing pins the tab and marks it unsaved") {
            workspace.tab("README.md").value as? String == "Unsaved changes"
        }
        XCTAssertEqual(workspace.disk("README.md"), Self.readme, "Nothing is written before ⌘S")

        app.typeKey("s", modifierFlags: .command)
        try waitUntil("⌘S writes the typed text") { workspace.disk("README.md") == Self.readme + "typed by hand\n" }
        try waitUntil("the saved tab is clean and pinned") { workspace.tab("README.md").value as? String == "" }

        workspace.row("Long.swift").click()
        try waitUntil("the next click opens a preview instead of replacing the edited tab") {
            workspace.tab("Long.swift").value as? String == "Preview" && workspace.tab("README.md").exists
        }
        screenshot(workspace, "Typed and saved")
        report("type-save", "typing pinned README.md and marked it unsaved; ⌘S wrote it and cleared the mark")
    }

    @MainActor
    func testKeysFromTheEditorResponder() throws {
        let workspace = try launchWorkspace()
        let app = workspace.app
        var results: [String: Bool] = [:]
        func check(_ name: String, _ condition: () -> Bool) {
            results[name] = (try? waitUntil(name, condition)) != nil
        }
        func text(_ editor: XCUIElement) -> String { editor.exists ? editor.value as? String ?? "" : "" }

        workspace.row("README.md").doubleClick()
        workspace.row("Long.swift").doubleClick()
        try waitUntil("two pinned tabs") { workspace.tab("README.md").exists && workspace.tab("Long.swift").exists }
        let readme = workspace.editor(showing: Self.readme)
        let long = workspace.editor(showing: Self.long)
        let longText = { text(workspace.window.textViews.matching(NSPredicate(format: "value CONTAINS 'line2000'")).firstMatch) }
        workspace.tab("README.md").click()
        XCTAssertTrue(readme.waitForExistence(timeout: 5))
        workspace.focus(readme)
        app.typeText("k1")
        check("keys reach README.md's editor") { text(readme).contains("k1") }

        app.typeKey("2", modifierFlags: [.command, .option])
        check("⌥⌘2 from the editor selects the second tab") { long.exists && !readme.exists }
        app.typeKey(.upArrow, modifierFlags: .command)
        app.typeText("k2")
        check("keys after the tab switch reach Long.swift's editor") { text(workspace.editor(showing: "k2" + Self.long)).hasPrefix("k2let") }

        app.typeKey("z", modifierFlags: .command)
        check("⌘Z from the editor undoes typing") { workspace.editor(showing: Self.long).exists }

        app.typeKey("d", modifierFlags: [.command, .shift])
        check("⇧⌘D from the editor shows Changes") { !workspace.row("Sources").exists }
        app.typeKey("e", modifierFlags: [.command, .shift])
        check("⇧⌘E from the editor shows Files") { workspace.row("Sources").exists }
        app.typeText("k3")
        check("keys after the panel switch reach the editor") { longText().contains("k3") }

        app.typeKey("2", modifierFlags: .command)
        check("⌘2 from the editor selects the second project") { !workspace.tab("Long.swift").exists }
        app.typeKey("1", modifierFlags: .command)
        check("⌘1 brings the first project back") { workspace.tab("Long.swift").exists }
        app.typeText("k4")
        check("keys after the project switch reach the editor") { longText().contains("k3k4") }

        app.typeKey("s", modifierFlags: .command)
        check("⌘S from the editor saves its file") { longText().contains("k3k4") && workspace.disk("Long.swift") == longText() }
        check("⌘S leaves the other tab's unsaved edit alone") {
            workspace.disk("README.md") == Self.readme && workspace.tab("README.md").value as? String == "Unsaved changes"
        }

        screenshot(workspace, "Keys from the editor")
        let failed = results.filter { !$0.value }.keys.sorted()
        report("editor-keys", "\(results.count - failed.count)/\(results.count) passed, failed=\(failed)")
        XCTAssertEqual(failed, [])
    }

    @MainActor
    func testUndoStaysWithEachDocumentAcrossTabSwitches() throws {
        let workspace = try launchWorkspace()
        let app = workspace.app
        func text(_ editor: XCUIElement) -> String { editor.exists ? editor.value as? String ?? "" : "" }
        let shown = { text(workspace.window.textViews.matching(NSPredicate(format: "value CONTAINS 'Fixture' OR value CONTAINS 'line2000'")).firstMatch) }

        workspace.row("README.md").doubleClick()
        workspace.row("Long.swift").doubleClick()
        try waitUntil("two pinned tabs") { workspace.tab("README.md").exists && workspace.tab("Long.swift").exists }
        workspace.tab("README.md").click()
        let readme = workspace.editor(showing: Self.readme)
        XCTAssertTrue(readme.waitForExistence(timeout: 5))
        workspace.focus(readme)
        app.typeText("a1")
        try waitUntil("README.md takes the typing") { shown().hasSuffix("a1") }

        app.typeKey("2", modifierFlags: [.command, .option])
        try waitUntil("Long.swift shows") { shown().hasPrefix(Self.long.prefix(40)) }
        app.typeKey(.upArrow, modifierFlags: .command)
        app.typeText("b1")
        try waitUntil("Long.swift takes the typing") { shown().hasPrefix("b1let") }

        app.typeKey("1", modifierFlags: [.command, .option])
        try waitUntil("README.md shows its draft") { shown() == Self.readme + "a1" }
        app.typeKey("z", modifierFlags: .command)
        try waitUntil("⌘Z undoes README.md's typing, not Long.swift's") { shown() == Self.readme }
        app.typeKey("z", modifierFlags: [.command, .shift])
        try waitUntil("⇧⌘Z redoes it") { shown() == Self.readme + "a1" }

        app.typeKey("2", modifierFlags: [.command, .option])
        try waitUntil("Long.swift kept its draft") { shown().hasPrefix("b1let") }
        app.typeKey("z", modifierFlags: .command)
        try waitUntil("⌘Z undoes Long.swift's typing") { shown() == Self.long }
        report("undo-per-document", "⌘Z and ⇧⌘Z undid and redid each tab's own typing after tab switches")
    }

    /// Warm keystroke to glyph on screen, on the 2,000-line file. Each sample starts when the key down reaches the
    /// session (a listen-only event tap) and ends at the display time of the first captured frame of the editor's
    /// top lines that changed by more than a caret blink. A runner without Screen Recording gets an inferred number from
    /// XCTest round trips instead.
    @MainActor
    func testKeystrokeToGlyph() throws {
        let workspace = try launchWorkspace()
        let app = workspace.app
        let canCapture = CGPreflightScreenCaptureAccess()
        let canListen = CGPreflightListenEventAccess()
        // Each typeKey costs XCTest 0.3–1 s, so only the frame probe, which matches keystrokes to frames, pays for 24 spaced samples.
        let samples = canCapture ? 24 : 12
        report("permissions", "screen capture \(canCapture), listen events \(canListen)")

        /// Interleaves Shift alone, which costs the editor nothing, with a glyph, so XCTest's own synthesis and idle
        /// wait cancel out of the difference.
        func roundTrips(_ count: Int) -> (glyph: [Double], shift: [Double], calls: [(start: UInt64, end: UInt64)]) {
            var result: (glyph: [Double], shift: [Double], calls: [(start: UInt64, end: UInt64)]) = ([], [], [])
            for _ in 0..<count {
                var start = mach_absolute_time()
                app.typeKey(.shift, modifierFlags: [])
                result.shift.append(GlyphProbe.milliseconds(mach_absolute_time() - start))
                if canCapture { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
                start = mach_absolute_time()
                app.typeKey("x", modifierFlags: [])
                let end = mach_absolute_time()
                result.calls.append((start, end))
                result.glyph.append(GlyphProbe.milliseconds(end - start))
                if canCapture { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }
            }
            return result
        }
        let median = { (values: [Double]) in values.sorted()[values.count / 2] }
        let difference = { (trips: (glyph: [Double], shift: [Double], calls: [(start: UInt64, end: UInt64)])) in
            String(format: "%.1f ms", median(trips.glyph) - median(trips.shift))
        }

        workspace.row("README.md").doubleClick()
        let small = workspace.editor(showing: Self.readme)
        XCTAssertTrue(small.waitForExistence(timeout: 5))
        workspace.focus(small)
        let smallTrips = roundTrips(samples / 2)

        workspace.row("Long.swift").doubleClick()
        let editor = workspace.editor(showing: Self.long)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        workspace.focus(editor)
        app.typeKey(.upArrow, modifierFlags: .command)
        app.typeText("warm")

        // Without these grants the probe would raise a system prompt, so it is skipped instead.
        let probe: GlyphProbe? = canCapture ? try GlyphProbe(window: workspace.window, region: editor, listen: canListen) : nil
        defer { probe?.stop() }
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        probe?.markQuiet()
        let trips = roundTrips(samples)
        try waitUntil("every keystroke lands") {
            workspace.editor(showing: "warm" + String(repeating: "x", count: samples)).exists
        }
        report("xctest-round-trip", "typeKey to app idle on the 2,000-line file, a glyph: \(GlyphProbe.summary(trips.glyph)); " +
               "Shift alone: \(GlyphProbe.summary(trips.shift)); glyph minus Shift \(difference(trips)). " +
               "On the 1-line README.md, glyph minus Shift \(difference(smallTrips))")

        guard let probe else {
            return report("keystroke-to-glyph", "display time unmeasured: the UI test runner has no Screen Recording grant. " +
                          "Upper bound from XCTest: a keystroke costs the app \(difference(trips)) (median) until it is idle " +
                          "on the 2,000-line file and \(difference(smallTrips)) on a 1-line file, accessibility client included")
        }
        let result = probe.latencies(for: trips.calls)
        report("keystroke-to-glyph", "\(result.origin) to first changed frame, \(GlyphProbe.summary(result.latencies)); " +
               "quiet-frame change \(result.quietChange) px, threshold \(result.threshold) px, " +
               "\(result.latencies.count)/\(samples) keystrokes matched")
        XCTAssertGreaterThanOrEqual(result.latencies.count, samples * 2 / 3, "Most keystrokes should match a frame")
    }
}

private final class GlyphProbe: NSObject, SCStreamOutput {
    struct Result {
        let origin: String
        let latencies: [Double]
        let quietChange: Int
        let threshold: Int
    }

    private struct Frame {
        let time: UInt64
        let changed: Int
    }

    private static let keyX: Int64 = 7

    private let lock = NSLock()
    private var keyDowns: [UInt64] = []
    private var frames: [Frame] = []
    private var previous: [UInt8]?
    private var quietChange = 0
    private var stream: SCStream?
    private var tap: CFMachPort?
    private var tapLoop: CFRunLoop?

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    init(window: XCUIElement, region: XCUIElement, listen: Bool) throws {
        super.init()
        let windowFrame = window.frame
        let editorFrame = region.frame
        let content = try Self.wait { done in SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true, completionHandler: done) }
        guard let target = content.windows.first(where: {
            $0.windowLayer == 0 && abs($0.frame.minX - windowFrame.minX) < 2 && abs($0.frame.minY - windowFrame.minY) < 2 &&
                abs($0.frame.width - windowFrame.width) < 2
        }) else { throw Failure(description: "No capturable window matches the workspace window") }

        let config = SCStreamConfiguration()
        let scale = NSScreen.screens.first { $0.frame.intersects(windowFrame) }?.backingScaleFactor ?? 2
        config.sourceRect = CGRect(x: editorFrame.minX - windowFrame.minX, y: editorFrame.minY - windowFrame.minY,
                                   width: min(editorFrame.width, 700), height: 60)
        config.width = Int(config.sourceRect.width * scale)
        config.height = Int(config.sourceRect.height * scale)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        config.queueDepth = 6
        config.showsCursor = false
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "p3-15c.frames"))
        try Self.waitDone { stream.startCapture(completionHandler: $0) }
        self.stream = stream
        if listen { try startTap() }
    }

    func stop() {
        stream?.stopCapture { _ in }
        if let tapLoop { CFRunLoopStop(tapLoop) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    func markQuiet() {
        lock.withLock { quietChange = frames.map(\.changed).max() ?? 0 }
    }

    func latencies(for calls: [(start: UInt64, end: UInt64)]) -> Result {
        let (keys, frames, quiet) = lock.withLock { (keyDowns, self.frames, quietChange) }
        let threshold = max(quiet * 3, 400)
        var latencies: [Double] = []
        for (index, call) in calls.enumerated() {
            let next = index + 1 < calls.count ? calls[index + 1].start : UInt64.max
            let origin: UInt64? = tap == nil ? call.start : keys.first { $0 >= call.start && $0 <= call.end }
            guard let origin,
                  let frame = frames.first(where: { $0.time > origin && $0.time < next && $0.changed > threshold }) else { continue }
            latencies.append(Self.milliseconds(frame.time - origin))
        }
        return Result(origin: tap == nil ? "typeKey call (no event tap grant)" : "key down at the session event tap",
                      latencies: latencies, quietChange: quiet, threshold: threshold)
    }

    static func milliseconds(_ ticks: UInt64) -> Double {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(ticks) * Double(base.numer) / Double(base.denom) / 1_000_000
    }

    static func summary(_ values: [Double]) -> String {
        guard !values.isEmpty else { return "no samples" }
        let sorted = values.sorted()
        let at = { (q: Double) in sorted[min(sorted.count - 1, Int((Double(sorted.count) * q).rounded(.down)))] }
        return String(format: "n=%d median %.1f ms, p95 %.1f ms, min %.1f ms, max %.1f ms",
                      sorted.count, at(0.5), at(0.95), sorted.first!, sorted.last!)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first, let status = info[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
              let time = info[.displayTime] as? UInt64, let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let width = CVPixelBufferGetWidth(image)
        let height = CVPixelBufferGetHeight(image)
        let stride = CVPixelBufferGetBytesPerRow(image)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            pixels.withUnsafeMutableBytes { $0.baseAddress!.advanced(by: row * width * 4).copyMemory(from: base.advanced(by: row * stride), byteCount: width * 4) }
        }
        lock.withLock {
            var changed = 0
            if let previous, previous.count == pixels.count {
                for index in Swift.stride(from: 0, to: pixels.count, by: 4) where
                    abs(Int(pixels[index]) - Int(previous[index])) + abs(Int(pixels[index + 1]) - Int(previous[index + 1])) +
                    abs(Int(pixels[index + 2]) - Int(previous[index + 2])) > 48 {
                    changed += 1
                }
            }
            previous = pixels
            frames.append(Frame(time: time, changed: changed))
        }
    }

    private func keyDown(_ event: CGEvent) {
        let now = mach_absolute_time()
        guard event.getIntegerValueField(.keyboardEventKeycode) == Self.keyX else { return }
        lock.withLock { keyDowns.append(now) }
    }

    private func startTap() throws {
        let callback: CGEventTapCallBack = { _, type, event, info in
            if type == .keyDown, let info { Unmanaged<GlyphProbe>.fromOpaque(info).takeUnretainedValue().keyDown(event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { throw Failure(description: "The listen-only event tap could not be created") }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let started = DispatchSemaphore(value: 0)
        Thread { [self] in
            tapLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(tapLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            started.signal()
            CFRunLoopRun()
        }.start()
        started.wait()
    }

    /// Blocks on a completion-handler API; the handler runs on a ScreenCaptureKit queue, not this thread.
    private static func wait<T>(_ call: (@escaping (T?, Error?) -> Void) -> Void) throws -> T {
        let done = DispatchSemaphore(value: 0)
        var value: T?
        var failure: Error?
        call { value = $0; failure = $1; done.signal() }
        guard done.wait(timeout: .now() + 10) == .success else { throw Failure(description: "ScreenCaptureKit timed out") }
        if let failure { throw failure }
        guard let value else { throw Failure(description: "ScreenCaptureKit returned nothing") }
        return value
    }

    private static func waitDone(_ call: (@escaping (Error?) -> Void) -> Void) throws {
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        call { failure = $0; done.signal() }
        guard done.wait(timeout: .now() + 10) == .success else { throw Failure(description: "ScreenCaptureKit timed out") }
        if let failure { throw failure }
    }
}
