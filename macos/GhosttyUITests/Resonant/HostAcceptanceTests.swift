import XCTest

/// Real-input acceptance of the variant A session host (P0-09c, PLAN 1.5).
///
/// Runs against a build that carries the P0-09 `SessionSwapProbe`, which `P0_09_SESSION_SWAP` starts in
/// place of the stock window. On any other build the probe window never appears and every test fails.
/// Each shell defines `k`, which appends `<mark> <tab> <shell pid>` to a file, so a typed `k <mark>`
/// proves which pane received the keys.
final class HostAcceptanceTests: ResonantUITestCase {
    private static let lightsTop = 19.0

    private enum Route { case key, click }

    private struct TimedOut: Error, CustomStringConvertible {
        let description: String
    }

    private struct Line {
        let tab: String
        let pid: String
    }

    private struct Probe {
        let app: XCUIApplication
        let window: XCUIElement
        let scratch: URL

        var terminals: XCUIElementQuery { window.textViews }
        var editor: XCUIElement {
            window.textViews.containing(NSPredicate(format: "value CONTAINS 'FILE TAB'")).firstMatch
        }

        func show(_ tab: String, by route: Route) {
            switch route {
            case .key: app.typeKey(["A": "1", "B": "2", "File": "3"][tab]!, modifierFlags: .command)
            case .click: window.buttons[tab].click()
            }
        }

        func mark(_ name: String) { app.typeText("k \(name)\r") }

        /// Drags the bottom-right corner, which forces a layout pass on the window.
        func resize(by delta: CGFloat) {
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -3, dy: -3))
            corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: delta, dy: delta)))
        }

        var editorText: String {
            let editor = self.editor
            return editor.exists ? editor.value as? String ?? "" : ""
        }

        func lines() -> [String: Line] {
            let text = (try? String(contentsOf: scratch.appendingPathComponent("typed"), encoding: .utf8)) ?? ""
            var lines: [String: Line] = [:]
            for row in text.split(separator: "\n") {
                let fields = row.split(separator: " ").map(String.init)
                if fields.count == 3 { lines[fields[0]] = Line(tab: fields[1], pid: fields[2]) }
            }
            return lines
        }

        func shellPid(_ tab: String) throws -> String {
            let env = try String(contentsOf: scratch.appendingPathComponent("\(tab).env"), encoding: .utf8)
            return String(env.split(separator: "\n").first ?? "")
        }

        /// Lights' vertical centers, in points below the window's top edge.
        func lightCenters() -> [Double] {
            let top = window.frame.minY
            return [XCUIIdentifierCloseWindow, XCUIIdentifierMinimizeWindow, XCUIIdentifierFullScreenWindow].map {
                window.buttons[$0].frame.midY - top
            }
        }
    }

    @MainActor
    private func launchProbe() throws -> Probe {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("p0-09c-\(UUID().uuidString)")
        let config = directory.appendingPathComponent("config/ghostty/config.ghostty")
        let scratch = directory.appendingPathComponent("scratch")
        let app = XCUIApplication()
        let defaultsSuite = "ResonantUITests.\(directory.lastPathComponent)"
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { @MainActor in
            if app.state != .notRunning { app.terminate() }
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuite)
            try FileManager.default.removeItem(at: directory)
        }

        try """
        window-save-state = never
        confirm-close-surface = false
        quit-after-last-window-closed = true
        """.write(to: config, atomically: true, encoding: .utf8)
        let typed = scratch.appendingPathComponent("typed").path
        try """
        k() { print -r -- "$1 ${RESONANT_TAB_ID:-none} $$" >> '\(typed)' }
        """.write(to: directory.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)

        app.launchArguments = ["--config-default-files=false", "--config-file=\(config.path)"]
        app.launchEnvironment["GHOSTTY_CONFIG_PATH"] = config.path
        app.launchEnvironment["GHOSTTY_USER_DEFAULTS_SUITE"] = defaultsSuite
        app.launchEnvironment["XDG_CONFIG_HOME"] = config.deletingLastPathComponent().deletingLastPathComponent().path
        app.launchEnvironment["ZDOTDIR"] = directory.path
        app.launchEnvironment["LLVM_PROFILE_FILE"] = directory.appendingPathComponent("%p.profraw").path
        app.launchEnvironment["P0_09_SESSION_SWAP"] = scratch.path
        app.launchEnvironment["P0_09_SPLIT_ENV"] = "1"
        app.launch()

        let isFileButton = NSPredicate(format: "elementType == %lu AND title == 'File'", XCUIElement.ElementType.button.rawValue)
        let window = app.windows.containing(isFileButton).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), "The P0-09 probe window should open")
        // An XCTest launch also opens a stock window, which would compete for key focus.
        let stock = app.windows["TerminalWindowRestoration"]
        if stock.waitForExistence(timeout: 2) { stock.buttons[XCUIIdentifierCloseWindow].click() }
        window.buttons["A"].click()
        let probe = Probe(app: app, window: window, scratch: scratch)
        try waitUntil("both shells start") { (try? probe.shellPid("A")) != nil && (try? probe.shellPid("B")) != nil }
        return probe
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { throw TimedOut(description: "Timed out waiting until \(what)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func report(_ name: String, _ text: String) {
        print("HostAcceptance \(name): \(text)")
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func screenshot(_ probe: Probe, _ name: String) {
        let attachment = XCTAttachment(screenshot: probe.window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Splits tab A and returns the shell pid each terminal tab should receive keys in.
    @MainActor
    private func splitA(_ probe: Probe) throws -> [String: String] {
        probe.app.typeKey("d", modifierFlags: .command)
        try waitUntil("tab A shows two panes") { probe.terminals.count == 2 }
        probe.mark("split")
        try waitUntil("the split pane runs k") { probe.lines()["split"] != nil }
        return ["A": probe.lines()["split"]!.pid, "B": try probe.shellPid("B")]
    }

    /// Shows a terminal tab `arrivals` times and types a mark right after each switch. Every third
    /// arrival comes from the file tab, every tenth follows a window resize, and the route alternates in pairs.
    @MainActor
    private func runFocusRound(arrivals: Int, from first: Int) throws {
        let probe = try launchProbe()
        let pane = try splitA(probe)
        var fileMarks: [String] = []
        var expected: [String: String] = [:]
        for i in first..<(first + arrivals) {
            let tab = i.isMultiple(of: 2) ? "B" : "A"
            let route: Route = (i / 2).isMultiple(of: 2) ? .key : .click
            if i.isMultiple(of: 3) {
                probe.show("File", by: route)
                probe.app.typeText("f\(i) ")
                fileMarks.append("f\(i) ")
            }
            if i % 10 == 5 { probe.resize(by: i % 20 == 5 ? -60 : 60) }
            probe.show(tab, by: route)
            probe.mark("\(i)")
            expected["\(i)"] = tab
        }
        try? waitUntil("every mark lands") { probe.lines().keys.filter { expected[$0] != nil }.count == arrivals }

        let lines = probe.lines()
        var wrong: [String] = []
        var lost: [String] = []
        for (mark, tab) in expected.sorted(by: { Int($0.key)! < Int($1.key)! }) {
            guard let line = lines[mark] else { lost.append(mark); continue }
            if line.tab != tab || line.pid != pane[tab] { wrong.append("\(mark)->\(line.tab)/\(line.pid)") }
        }
        probe.show("File", by: .key)
        let editorText = probe.editorText
        let fileLost = fileMarks.filter { !editorText.contains($0) }
        screenshot(probe, "Focus round from \(first)")
        report("focus-\(first)", "terminal \(arrivals - wrong.count - lost.count)/\(arrivals) reached, " +
               "wrong=\(wrong) lost=\(lost); file \(fileMarks.count - fileLost.count)/\(fileMarks.count) reached, " +
               "lost=\(fileLost)")
        XCTAssertEqual(wrong, [], "Typed keys reached another pane")
        XCTAssertEqual(lost, [], "Typed keys were lost")
        XCTAssertEqual(fileLost, [], "Keys typed into the file tab were lost")
    }

    // Five rounds of ten keep each test under the runner's 60 s allowance.
    @MainActor func testFocusAfterSwitchRound1() throws { try runFocusRound(arrivals: 10, from: 0) }
    @MainActor func testFocusAfterSwitchRound2() throws { try runFocusRound(arrivals: 10, from: 10) }
    @MainActor func testFocusAfterSwitchRound3() throws { try runFocusRound(arrivals: 10, from: 20) }
    @MainActor func testFocusAfterSwitchRound4() throws { try runFocusRound(arrivals: 10, from: 30) }
    @MainActor func testFocusAfterSwitchRound5() throws { try runFocusRound(arrivals: 10, from: 40) }

    @MainActor
    func testKeyEquivalentsFromTheTextView() throws {
        let probe = try launchProbe()
        let app = probe.app
        let pid = ["A": try probe.shellPid("A"), "B": try probe.shellPid("B")]
        var results: [String: Bool] = [:]

        func check(_ name: String, _ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(5)
            var ok = condition()
            while !ok && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                ok = condition()
            }
            results[name] = ok
        }
        func landed(_ mark: String, tab: String, pid expected: String?) -> Bool {
            guard let line = probe.lines()[mark] else { return false }
            return line.tab == tab && (expected == nil || line.pid == expected)
        }
        func editorContains(_ text: String) -> Bool { probe.editorText.contains(text) }

        app.typeKey("3", modifierFlags: .command)
        app.typeText("e1 ")
        check("cmd-3 from terminal, typing reaches editor") { editorContains("e1 ") }

        app.typeKey("1", modifierFlags: .command)
        probe.mark("m1")
        check("cmd-1 from editor reaches A") { landed("m1", tab: "A", pid: pid["A"]) }

        app.typeKey("3", modifierFlags: .command)
        app.typeKey("2", modifierFlags: .command)
        probe.mark("m2")
        check("cmd-2 from editor reaches B") { landed("m2", tab: "B", pid: pid["B"]) }

        app.typeKey("3", modifierFlags: .command)
        app.typeKey("t", modifierFlags: .command)
        try? waitUntil("the new tab's shell starts") { (try? probe.shellPid("N1")) != nil }
        probe.mark("m3")
        check("cmd-t from editor opens a tab that takes keys") {
            landed("m3", tab: "N1", pid: try? probe.shellPid("N1"))
        }

        let selectFile = app.buttons.containing(NSPredicate(format: "label CONTAINS[c] 'Resonant: Select File'")).firstMatch
        app.typeKey("3", modifierFlags: .command)
        app.typeKey("p", modifierFlags: [.command, .shift])
        check("cmd-shift-p from editor opens the palette") { selectFile.exists }
        app.typeKey(.escape, modifierFlags: [])
        check("escape closes the palette") { !selectFile.exists }
        app.typeText("e2 ")
        check("keys after the palette reach the editor") { editorContains("e2 ") }

        app.typeKey("z", modifierFlags: .command)
        check("cmd-z in the editor undoes typing") { !editorContains("e2 ") }

        app.typeKey("1", modifierFlags: .command)
        app.typeKey("p", modifierFlags: [.command, .shift])
        check("cmd-shift-p from a terminal opens the palette") { selectFile.exists }
        app.typeKey(.escape, modifierFlags: [])
        probe.mark("m4")
        check("keys after the palette reach the terminal") { landed("m4", tab: "A", pid: pid["A"]) }

        app.typeKey("p", modifierFlags: [.command, .shift])
        _ = selectFile.waitForExistence(timeout: 5)
        app.typeKey(.enter, modifierFlags: [])
        app.typeText("e3 ")
        check("palette command selects the file tab and keys follow") { editorContains("e3 ") }

        screenshot(probe, "Key equivalents")
        let failed = results.filter { !$0.value }.keys.sorted()
        report("key-equivalents", "\(results.count - failed.count)/\(results.count) passed, failed=\(failed)")
        XCTAssertEqual(failed, [])
    }

    @MainActor
    func testSplitUndoStaysInItsTab() throws {
        let probe = try launchProbe()
        let app = probe.app
        app.typeKey("d", modifierFlags: .command)
        try waitUntil("tab A shows two panes") { probe.terminals.count == 2 }

        app.typeKey("2", modifierFlags: .command)
        try waitUntil("tab B shows one pane") { probe.terminals.count == 1 }
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("1", modifierFlags: .command)
        let afterUndoInB = (try? waitUntil("tab A shows its panes") { probe.terminals.count == 2 }) != nil

        app.typeKey("z", modifierFlags: .command)
        let undoInA = (try? waitUntil("undo in A removes the split") { probe.terminals.count == 1 }) != nil
        app.typeKey("y", modifierFlags: .command)
        let redoInA = (try? waitUntil("redo in A restores the split") { probe.terminals.count == 2 }) != nil

        app.typeKey("2", modifierFlags: .command)
        let bUntouched = (try? waitUntil("tab B still has one pane") { probe.terminals.count == 1 }) != nil

        screenshot(probe, "Split undo")
        report("split-undo", "undo in B left A split=\(afterUndoInB), undo in A=\(undoInA), " +
               "redo in A=\(redoInA), B untouched=\(bUntouched)")
        XCTAssertTrue(afterUndoInB && undoInA && redoInA && bUntouched)
    }

    @MainActor
    func testTrafficLightsStayCentered() throws {
        let probe = try launchProbe()
        var samples: [(String, [Double])] = [("launch", probe.lightCenters())]
        let steps: [(String, () -> Void)] = [
            ("cmd-2", { probe.show("B", by: .key) }),
            ("cmd-3", { probe.show("File", by: .key) }),
            ("click A", { probe.show("A", by: .click) }),
            ("split", { probe.app.typeKey("d", modifierFlags: .command) }),
            ("click B", { probe.show("B", by: .click) }),
            ("shrink", { probe.resize(by: -60) }),
            ("cmd-1", { probe.show("A", by: .key) }),
            ("click File", { probe.show("File", by: .click) }),
            ("grow", { probe.resize(by: 60) }),
            ("cmd-2 again", { probe.show("B", by: .key) }),
            ("cmd-t", { probe.app.typeKey("t", modifierFlags: .command) }),
            ("cmd-1 again", { probe.show("A", by: .key) }),
        ]
        for (name, step) in steps {
            step()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            samples.append((name, probe.lightCenters()))
        }

        let off = samples.filter { $0.1.contains { abs($0 - Self.lightsTop) > 0.5 } }
        let all = samples.flatMap(\.1)
        screenshot(probe, "Traffic lights")
        report("traffic-lights", "\(samples.count - off.count)/\(samples.count) samples at \(Self.lightsTop) pt, " +
               "range \(all.min()!)...\(all.max()!), off=\(off.map { "\($0.0)=\($0.1)" })")
        XCTAssertEqual(off.count, 0, "Traffic-light centers moved off \(Self.lightsTop) pt")
    }
}
